import AppKit
import Foundation
import Observation
import TouchBridgeCore
import TouchBridgeRuntime

@MainActor
@Observable
final class BridgeAppModel {
    private let engine: BridgeEngine
    private var saveWorkItem: DispatchWorkItem?
    private var permissionTimer: Timer?

    var config: TouchBridgeConfig
    var isPaused: Bool = false
    var isRebelleFocused: Bool = false
    var frontmostAppName: String = "Unknown"
    var attachedDevices: [TrackpadDeviceInfo] = []
    var allDetectedDevices: [TrackpadDeviceInfo] = []
    var eventTapActive: Bool = false
    var permissions: PermissionStatus = .current()
    var lastEventDescription: String?
    var launchAtLogin: Bool = LaunchAgentManager.isEnabled

    var menuBarSymbol: String {
        if !permissions.allGranted || !eventTapActive {
            return "exclamationmark.triangle"
        }
        if isPaused {
            return "hand.raised.slash"
        }
        return isRebelleFocused ? "hand.draw.fill" : "hand.draw"
    }

    var statusLabel: String {
        if !permissions.allGranted || !eventTapActive {
            return "Permissions Needed"
        }
        if isPaused {
            return "Paused"
        }
        return isRebelleFocused ? "Active in Rebelle" : "Standby (\(frontmostAppName))"
    }

    init(startEngine: Bool = true) {
        let engine = BridgeEngine(
            options: BridgeEngine.RuntimeOptions(
                configURL: TouchBridgeConfig.defaultConfigURL,
                deviceSelectionOverride: nil,
                debug: false,
                dryRun: !startEngine,
                noSuppress: !startEngine,
                consoleLogging: false,
                installSignalHandlers: false
            )
        )
        self.engine = engine
        self.config = engine.currentConfig()

        guard startEngine else {
            self.config = .default
            self.isPaused = false
            self.isRebelleFocused = true
            self.frontmostAppName = "Rebelle 8"
            self.eventTapActive = true
            self.permissions = PermissionStatus(accessibility: true, inputMonitoring: true, postEvents: true)
            self.lastEventDescription = "2F Tap → E (toggle)"
            let magicTrackpad = TrackpadDeviceInfo(
                deviceID: 288230378110092625,
                isBuiltIn: false,
                widthMM: 156.0,
                heightMM: 110.4,
                sensorCols: 30,
                sensorRows: 22,
                familyID: 129
            )
            self.attachedDevices = [magicTrackpad]
            self.allDetectedDevices = [magicTrackpad]
            return
        }

        engine.onStatusChange = { [weak self] snapshot in
            Task { @MainActor [weak self] in
                self?.applySnapshot(snapshot)
            }
        }

        _ = engine.start()
        applySnapshot(engine.currentSnapshot())

        // Poll permission state gently while missing so the banner clears automatically once granted.
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshPermissions()
            }
        }
    }

    func togglePaused(_ paused: Bool) {
        isPaused = paused
        engine.setPaused(paused)
    }

    func commitConfig(_ updated: TouchBridgeConfig, immediate: Bool = false) {
        let validated = updated.validated()
        config = validated

        saveWorkItem?.cancel()
        if immediate {
            engine.updateConfig(validated, saveToDisk: true)
            return
        }

        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.engine.updateConfig(self.config, saveToDisk: true)
            }
        }
        saveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(120), execute: work)
    }

    func resetDefaults() {
        commitConfig(.default, immediate: true)
    }

    func reloadDevices() {
        engine.reloadDevices()
    }

    func refreshPermissions() {
        let current = PermissionStatus.current()
        if current != permissions {
            permissions = current
        }
        if current.allGranted && !eventTapActive {
            engine.retryEventTapIfNeeded()
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAgentManager.setEnabled(enabled)
            launchAtLogin = LaunchAgentManager.isEnabled
        } catch {
            launchAtLogin = LaunchAgentManager.isEnabled
        }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func openInputMonitoringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    func openConfigFile() {
        let url = TouchBridgeConfig.defaultConfigURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? config.save(to: url)
        }
        NSWorkspace.shared.open(url)
    }

    func quitApp() {
        permissionTimer?.invalidate()
        engine.stop()
        NSApplication.shared.terminate(nil)
    }

    func relaunchApp() {
        let bundleURL = Bundle.main.bundleURL
        permissionTimer?.invalidate()
        engine.stop()

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-n", bundleURL.path]
        try? task.run()

        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150)) {
            NSApplication.shared.terminate(nil)
        }
    }

    private func applySnapshot(_ snapshot: BridgeStatusSnapshot) {
        isPaused = snapshot.isPaused
        isRebelleFocused = snapshot.isRebelleFocused
        frontmostAppName = snapshot.frontmostAppName
        attachedDevices = snapshot.attachedDevices
        allDetectedDevices = snapshot.allDetectedDevices
        eventTapActive = snapshot.eventTapActive
        permissions = snapshot.permissions
        lastEventDescription = snapshot.lastEventDescription
        if config != snapshot.config {
            config = snapshot.config
        }
    }
}
