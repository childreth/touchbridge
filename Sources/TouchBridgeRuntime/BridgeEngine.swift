import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import TouchBridgeCore

public struct PermissionStatus: Sendable, Equatable {
    public let accessibility: Bool
    public let inputMonitoring: Bool
    public let postEvents: Bool

    public var allGranted: Bool {
        accessibility && inputMonitoring && postEvents
    }

    public init(accessibility: Bool, inputMonitoring: Bool, postEvents: Bool) {
        self.accessibility = accessibility
        self.inputMonitoring = inputMonitoring
        self.postEvents = postEvents
    }

    public static func current() -> PermissionStatus {
        PermissionStatus(
            accessibility: AXIsProcessTrusted(),
            inputMonitoring: CGPreflightListenEventAccess(),
            postEvents: CGPreflightPostEventAccess()
        )
    }
}

public struct BridgeStatusSnapshot: Sendable, Equatable {
    public let isRunning: Bool
    public let isPaused: Bool
    public let isRebelleFocused: Bool
    public let frontmostAppName: String
    public let frontmostBundleID: String?
    public let attachedDevices: [TrackpadDeviceInfo]
    public let allDetectedDevices: [TrackpadDeviceInfo]
    public let eventTapActive: Bool
    public let permissions: PermissionStatus
    public let lastEventDescription: String?
    public let config: TouchBridgeConfig
}

public final class BridgeEngine: @unchecked Sendable {
    public struct RuntimeOptions: Sendable {
        public var configURL: URL
        public var deviceSelectionOverride: TrackpadDeviceMode?
        public var debug: Bool
        public var dryRun: Bool
        public var noSuppress: Bool
        public var consoleLogging: Bool
        public var installSignalHandlers: Bool

        public init(
            configURL: URL = TouchBridgeConfig.defaultConfigURL,
            deviceSelectionOverride: TrackpadDeviceMode? = nil,
            debug: Bool = false,
            dryRun: Bool = false,
            noSuppress: Bool = false,
            consoleLogging: Bool = true,
            installSignalHandlers: Bool = true
        ) {
            self.configURL = configURL
            self.deviceSelectionOverride = deviceSelectionOverride
            self.debug = debug
            self.dryRun = dryRun
            self.noSuppress = noSuppress
            self.consoleLogging = consoleLogging
            self.installSignalHandlers = installSignalHandlers
        }
    }

    private let options: RuntimeOptions
    private let processingQueue = DispatchQueue(label: "touchbridge.engine", qos: .userInteractive)
    private let synthesizer: EventSynthesizer
    private var configWatcher: ConfigWatcher?
    private var eventTap: EventTapController?

    private var stateMachine: GestureStateMachine
    private var isRunning: Bool = false
    private var isPaused: Bool = false
    private var isRebelleFocused: Bool = false
    private var currentFrontmostAppName: String = "Unknown"
    private var currentFrontmostBundleID: String?
    private var currentFrontmostPID: pid_t?
    private var activeTrackpadDeviceID: UInt64?
    private var attachedDevices: [TrackpadDeviceInfo] = []
    private var allDetectedDevices: [TrackpadDeviceInfo] = []
    private var lastEventDescription: String?

    private var watchdogTimer: DispatchSourceTimer?
    private var workspaceObserver: NSObjectProtocol?
    private var sigintSource: DispatchSourceSignal?
    private var sigtermSource: DispatchSourceSignal?
    private var lastDebugLogTime: Double = 0.0
    private var lastRawTouchLogTime: Double = 0.0

    public var onStatusChange: (@Sendable (BridgeStatusSnapshot) -> Void)?

    public init(options: RuntimeOptions = RuntimeOptions()) {
        self.options = options
        self.synthesizer = EventSynthesizer(dryRun: options.dryRun)
        self.stateMachine = GestureStateMachine(config: .default)

        let watcher = ConfigWatcher(
            configURL: options.configURL,
            logEnabled: options.consoleLogging
        ) { [weak self] newConfig in
            self?.handleConfigReload(newConfig)
        }
        let loaded = watcher.loadInitialConfig()
        self.stateMachine.updateConfig(loaded)
        self.configWatcher = watcher
    }

    public func currentConfig() -> TouchBridgeConfig {
        processingQueue.sync { stateMachine.config }
    }

    public func currentSnapshot() -> BridgeStatusSnapshot {
        processingQueue.sync { makeSnapshotLocked() }
    }

    @discardableResult
    public func start() -> Bool {
        let initialApp = NSWorkspace.shared.frontmostApplication
        let initialBundleID = initialApp?.bundleIdentifier
        let initialPID = initialApp?.processIdentifier
        let initialName = initialApp?.localizedName ?? "Unknown"

        let (active, prefix) = processingQueue.sync { () -> (Bool, String) in
            currentFrontmostAppName = initialName
            currentFrontmostBundleID = initialBundleID
            currentFrontmostPID = initialPID
            isRebelleFocused = stateMachine.config.matchesBundleIdentifier(initialBundleID)
            let effectiveActive = isRebelleFocused && !isPaused
            _ = stateMachine.setRebelleActive(effectiveActive)
            return (effectiveActive, stateMachine.config.rebelleBundlePrefix)
        }

        if options.consoleLogging {
            print("[BRIDGE] Starting touchbridge (pid \(ProcessInfo.processInfo.processIdentifier))")
            print("[BRIDGE] Target bundle prefix: \(prefix)")
            print("[BRIDGE] Frontmost app: \(initialBundleID ?? "<none>") -> \(active ? "ACTIVE" : "PASS-THROUGH")")
        }

        let onSuppressed: (@Sendable (String) -> Void)?
        if options.debug && options.consoleLogging {
            onSuppressed = { [weak self] eventName in
                self?.logThrottledDebug("[SUPPRESS] swallowed native \(eventName)")
            }
        } else {
            onSuppressed = nil
        }

        let tapController = EventTapController(
            suppressEnabled: !options.noSuppress,
            onNonSyntheticMouseDown: { [weak self] in
                self?.handlePenConflict()
            },
            onSuppressedEvent: onSuppressed
        )
        tapController.updateState(isRebelleActive: active, shouldSuppressNativeEvents: false)

        let tapStarted = tapController.start()
        if tapStarted {
            self.eventTap = tapController
            if options.consoleLogging {
                print("[BRIDGE] CGEventTap active.")
            }
        } else {
            if options.consoleLogging {
                print("[WARN] Failed to create CGEventTap (Accessibility / Input Monitoring permission required).")
            }
            if !options.dryRun && options.installSignalHandlers {
                return false
            }
        }

        setupWorkspaceObserver()
        if options.installSignalHandlers {
            setupSignalHandlers()
        }
        configWatcher?.startWatching(installSignalHandler: options.installSignalHandlers)
        startWatchdogTimer()
        attachTrackpads()

        processingQueue.sync {
            isRunning = true
            emitStatusLocked()
        }

        return tapStarted || options.dryRun || !options.installSignalHandlers
    }

    public func stop() {
        watchdogTimer?.cancel()
        watchdogTimer = nil

        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            workspaceObserver = nil
        }

        TrackpadDeviceManager.shared.stopListening()
        configWatcher?.stop()
        eventTap?.stop()
        eventTap = nil

        synthesizer.emergencyReleaseAll()

        processingQueue.sync {
            isRunning = false
            attachedDevices = []
            emitStatusLocked()
        }
    }

    public func setPaused(_ paused: Bool) {
        processingQueue.async { [weak self] in
            guard let self else { return }
            self.isPaused = paused
            let effectiveActive = self.isRebelleFocused && !paused
            let actions = self.stateMachine.setRebelleActive(effectiveActive)
            self.syncTapStateLocked()
            if !actions.isEmpty {
                self.executeActionsLocked(actions, now: ProcessInfo.processInfo.systemUptime)
            }
            self.emitStatusLocked()
        }
    }

    public func updateConfig(_ newConfig: TouchBridgeConfig, saveToDisk: Bool = true) {
        let validated = newConfig.validated()
        if saveToDisk {
            do {
                let dir = options.configURL.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let data = try validated.prettyJSONData()
                configWatcher?.recordSavedData(data)
                try data.write(to: options.configURL, options: .atomic)
            } catch {
                if options.consoleLogging {
                    print("[CONFIG] Failed to save config: \(error)")
                }
            }
        }

        let needsReattach = processingQueue.sync { () -> Bool in
            let oldDeviceMode = stateMachine.config.deviceMode
            stateMachine.updateConfig(validated)
            isRebelleFocused = validated.matchesBundleIdentifier(currentFrontmostBundleID)
            let effectiveActive = isRebelleFocused && !isPaused
            let actions = stateMachine.setRebelleActive(effectiveActive)
            syncTapStateLocked()
            if !actions.isEmpty {
                executeActionsLocked(actions, now: ProcessInfo.processInfo.systemUptime)
            }
            return options.deviceSelectionOverride == nil && oldDeviceMode != validated.deviceMode
        }

        if needsReattach {
            attachTrackpads()
        } else {
            processingQueue.async { [weak self] in
                self?.emitStatusLocked()
            }
        }
    }

    public func reloadDevices() {
        attachTrackpads()
    }

    public func retryEventTapIfNeeded() {
        guard eventTap == nil else {
            processingQueue.async { [weak self] in self?.emitStatusLocked() }
            return
        }
        let active = processingQueue.sync { isRebelleFocused && !isPaused }
        let tapController = EventTapController(
            suppressEnabled: !options.noSuppress,
            onNonSyntheticMouseDown: { [weak self] in
                self?.handlePenConflict()
            },
            onSuppressedEvent: nil
        )
        tapController.updateState(isRebelleActive: active, shouldSuppressNativeEvents: false)
        if tapController.start() {
            self.eventTap = tapController
        }
        processingQueue.async { [weak self] in
            self?.emitStatusLocked()
        }
    }

    // MARK: - Private

    private func attachTrackpads() {
        let selection = processingQueue.sync {
            options.deviceSelectionOverride ?? stateMachine.config.deviceMode
        }
        let all = TrackpadDeviceManager.shared.listDevices()
        let attached = TrackpadDeviceManager.shared.startListening(selection: selection) { [weak self] deviceID, points, timestamp in
            self?.processingQueue.async { [weak self] in
                self?.handleTouchFrameLocked(deviceID: deviceID, points: points, timestamp: timestamp)
            }
        }

        if options.consoleLogging {
            if attached.isEmpty {
                print("[WARN] No matching multitouch trackpads attached (filter: \(selection.rawValue)).")
            } else {
                for dev in attached {
                    print("[TRACKPAD] Attached: \(dev)")
                }
            }
        }

        processingQueue.async { [weak self] in
            guard let self else { return }
            self.allDetectedDevices = all
            self.attachedDevices = attached
            self.activeTrackpadDeviceID = nil
            self.emitStatusLocked()
        }
    }

    private func setupWorkspaceObserver() {
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier
            let pid = app?.processIdentifier
            let appName = app?.localizedName ?? "Unknown"
            self?.handleFrontmostAppChanged(bundleID: bundleID, pid: pid, appName: appName)
        }
    }

    private func setupSignalHandlers() {
        signal(SIGINT, SIG_IGN)
        let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        sigint.setEventHandler { [weak self] in
            print("\n[BRIDGE] Caught SIGINT — releasing any held inputs and exiting cleanly.")
            self?.stop()
            exit(0)
        }
        sigint.resume()
        sigintSource = sigint

        signal(SIGTERM, SIG_IGN)
        let sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        sigterm.setEventHandler { [weak self] in
            print("\n[BRIDGE] Caught SIGTERM — releasing any held inputs and exiting cleanly.")
            self?.stop()
            exit(0)
        }
        sigterm.resume()
        sigtermSource = sigterm
    }

    private func startWatchdogTimer() {
        let timer = DispatchSource.makeTimerSource(queue: processingQueue)
        timer.schedule(deadline: .now() + .milliseconds(50), repeating: .milliseconds(50))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let actions = self.stateMachine.checkWatchdog(nowSeconds: now)
            if self.stateMachine.activeTouchCount == 0 {
                self.activeTrackpadDeviceID = nil
            }
            self.syncTapStateLocked()
            if !actions.isEmpty {
                self.executeActionsLocked(actions, now: now)
            }
        }
        timer.resume()
        watchdogTimer = timer
    }

    private func handleFrontmostAppChanged(bundleID: String?, pid: pid_t?, appName: String) {
        processingQueue.async { [weak self] in
            guard let self else { return }
            let wasFocused = self.isRebelleFocused
            self.currentFrontmostAppName = appName
            self.currentFrontmostBundleID = bundleID
            self.currentFrontmostPID = pid
            self.isRebelleFocused = self.stateMachine.config.matchesBundleIdentifier(bundleID)

            let effectiveActive = self.isRebelleFocused && !self.isPaused
            let actions = self.stateMachine.setRebelleActive(effectiveActive)
            self.syncTapStateLocked()

            if self.options.consoleLogging && (wasFocused != self.isRebelleFocused || self.options.debug) {
                let status = effectiveActive ? "ACTIVE (Rebelle)" : "PASS-THROUGH"
                print("[FOCUS] \(appName) (\(bundleID ?? "nil")) -> \(status)")
            }

            if !actions.isEmpty {
                self.executeActionsLocked(actions, now: ProcessInfo.processInfo.systemUptime)
            }
            self.emitStatusLocked()
        }
    }

    private func handleConfigReload(_ newConfig: TouchBridgeConfig) {
        let needsReattach = processingQueue.sync { () -> Bool in
            let oldDeviceMode = stateMachine.config.deviceMode
            stateMachine.updateConfig(newConfig)
            isRebelleFocused = newConfig.matchesBundleIdentifier(currentFrontmostBundleID)
            let effectiveActive = isRebelleFocused && !isPaused
            let actions = stateMachine.setRebelleActive(effectiveActive)
            syncTapStateLocked()
            if !actions.isEmpty {
                executeActionsLocked(actions, now: ProcessInfo.processInfo.systemUptime)
            }
            return options.deviceSelectionOverride == nil && oldDeviceMode != newConfig.deviceMode
        }
        if needsReattach {
            attachTrackpads()
        } else {
            processingQueue.async { [weak self] in
                self?.emitStatusLocked()
            }
        }
    }

    private func handlePenConflict() {
        processingQueue.async { [weak self] in
            guard let self else { return }
            let actions = self.stateMachine.notifyPenConflict()
            self.syncTapStateLocked()
            if self.options.debug && self.options.consoleLogging && !actions.isEmpty {
                print("[SAFETY] Pen/mouse click detected mid-gesture — releasing synthesized input.")
            }
            if !actions.isEmpty {
                self.executeActionsLocked(actions, now: ProcessInfo.processInfo.systemUptime)
            }
        }
    }

    private func handleTouchFrameLocked(deviceID: UInt64, points: [TouchPoint], timestamp: Double) {
        let touching = points.filter(\.isTouching)

        if let activeID = activeTrackpadDeviceID, activeID != deviceID {
            if touching.isEmpty || stateMachine.activeTouchCount > 0 {
                return
            }
        }

        if touching.isEmpty {
            if activeTrackpadDeviceID == deviceID {
                activeTrackpadDeviceID = nil
            }
        } else {
            activeTrackpadDeviceID = deviceID
        }

        let effectiveActive = isRebelleFocused && !isPaused
        let pressedButtons = Self.currentPressedMouseButtonsMask()

        if options.debug && options.consoleLogging && effectiveActive {
            if touching.count == 2 && stateMachine.activeGestureMode == nil {
                let minInterval = Double(stateMachine.config.debugThrottleMs) / 1000.0
                if timestamp - lastRawTouchLogTime >= minInterval {
                    lastRawTouchLogTime = timestamp
                    let p0 = touching[0]
                    let p1 = touching[1]
                    print(String(
                        format: "[TOUCH 2F dev=%llu] id=%d(%.3f,%.3f) id=%d(%.3f,%.3f)",
                        deviceID, p0.id, p0.x, p0.y, p1.id, p1.x, p1.y
                    ))
                }
            }
        }

        let actions = stateMachine.processFrame(
            touches: points,
            isRebelleActive: effectiveActive,
            pressedMouseButtons: pressedButtons,
            timestampSeconds: timestamp
        )
        syncTapStateLocked()
        if !actions.isEmpty {
            executeActionsLocked(actions, now: timestamp)
        }
    }

    private func syncTapStateLocked() {
        eventTap?.updateState(
            isRebelleActive: isRebelleFocused && !isPaused,
            shouldSuppressNativeEvents: stateMachine.shouldSuppressNativeEvents
        )
    }

    private func executeActionsLocked(_ actions: [BridgeAction], now: Double) {
        let currentConfig = stateMachine.config
        let targetPID = currentFrontmostPID
        let throttleSec = Double(currentConfig.debugThrottleMs) / 1000.0
        var statusChanged = false

        for action in actions {
            switch action {
            case .beginGesture(let mode):
                if options.debug && options.consoleLogging {
                    print("[GESTURE] BEGIN \(mode.rawValue)")
                }
                lastEventDescription = "\(mode.rawValue)"
                statusChanged = true
                synthesizer.beginGesture(mode: mode, config: currentConfig, targetPID: targetPID)

            case .drag(let mode, let dx, let dy, let angleDegrees, let debugSummary):
                synthesizer.drag(mode: mode, dx: dx, dy: dy, angleDegrees: angleDegrees)
                if options.debug && options.consoleLogging && (now - lastDebugLogTime >= throttleSec) {
                    lastDebugLogTime = now
                    print(debugSummary)
                }

            case .endGesture(let mode, let reason):
                synthesizer.endGesture(mode: mode)
                if options.debug && options.consoleLogging {
                    print("[GESTURE] END \(mode.rawValue) (reason: \(reason))")
                }

            case .triggerTap(let fingerCount, let combo, let label):
                synthesizer.triggerKeyCombo(combo)
                let msg = fingerCount == 1 ? "Corner → \(label)" : "\(fingerCount)F Tap → \(label)"
                lastEventDescription = msg
                statusChanged = true
                if options.debug && options.consoleLogging {
                    print("[TAP] \(msg)")
                }

            case .triggerSequence(let combos, let label):
                synthesizer.triggerKeySequence(combos)
                lastEventDescription = label
                statusChanged = true
                if options.debug && options.consoleLogging {
                    print("[GESTURE] \(label)")
                }

            case .triggerStepKey(let combo, let label):
                synthesizer.triggerKeyCombo(combo)
                lastEventDescription = label
                statusChanged = true
                if options.debug && options.consoleLogging && (now - lastDebugLogTime >= throttleSec) {
                    lastDebugLogTime = now
                    print("[EDGE] \(label) (\(combo.displayString))")
                }

            case .beginHoldModifier(let combo, let label):
                synthesizer.beginHoldModifier(combo)
                lastEventDescription = "Holding \(combo.displayString)"
                statusChanged = true
                if options.debug && options.consoleLogging {
                    print("[HOLD] BEGIN \(label)")
                }

            case .endHoldModifier(let reason):
                synthesizer.endHoldModifier()
                lastEventDescription = nil
                statusChanged = true
                if options.debug && options.consoleLogging {
                    print("[HOLD] END (reason: \(reason))")
                }
            }
        }

        if statusChanged {
            emitStatusLocked()
        }
    }

    private func makeSnapshotLocked() -> BridgeStatusSnapshot {
        BridgeStatusSnapshot(
            isRunning: isRunning,
            isPaused: isPaused,
            isRebelleFocused: isRebelleFocused,
            frontmostAppName: currentFrontmostAppName,
            frontmostBundleID: currentFrontmostBundleID,
            attachedDevices: attachedDevices,
            allDetectedDevices: allDetectedDevices,
            eventTapActive: eventTap != nil,
            permissions: PermissionStatus.current(),
            lastEventDescription: lastEventDescription,
            config: stateMachine.config
        )
    }

    private func emitStatusLocked() {
        guard let onStatusChange else { return }
        let snapshot = makeSnapshotLocked()
        DispatchQueue.main.async {
            onStatusChange(snapshot)
        }
    }

    private func logThrottledDebug(_ message: String) {
        processingQueue.async { [weak self] in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let throttleSec = Double(self.stateMachine.config.debugThrottleMs) / 1000.0
            if now - self.lastDebugLogTime >= throttleSec {
                self.lastDebugLogTime = now
                print(message)
            }
        }
    }

    private static func currentPressedMouseButtonsMask() -> UInt32 {
        var mask: UInt32 = 0
        if CGEventSource.buttonState(.combinedSessionState, button: .left) {
            mask |= (1 << 0)
        }
        if CGEventSource.buttonState(.combinedSessionState, button: .right) {
            mask |= (1 << 1)
        }
        if CGEventSource.buttonState(.combinedSessionState, button: .center) {
            mask |= (1 << 2)
        }
        return mask
    }
}
