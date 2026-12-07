import Foundation

public enum RotateStyle: String, Codable, Sendable, Equatable {
    case circular
    case horizontal
}

public enum TrackpadDeviceMode: String, Codable, Sendable, Equatable, CaseIterable {
    case external
    case all
    case builtin
}

public enum KeyModifier: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case cmd
    case shift
    case alt
    case ctrl

    public var symbol: String {
        switch self {
        case .cmd: return "⌘"
        case .shift: return "⇧"
        case .alt: return "⌥"
        case .ctrl: return "⌃"
        }
    }
}

public struct KeyCombo: Codable, Sendable, Equatable {
    public var key: String
    public var modifiers: [KeyModifier]

    public init(key: String, modifiers: [KeyModifier] = []) {
        self.key = key.lowercased()
        self.modifiers = modifiers
    }

    public var displayString: String {
        let order: [KeyModifier] = [.ctrl, .alt, .shift, .cmd]
        let mods = order.filter { modifiers.contains($0) }.map(\.symbol).joined()
        if key.isEmpty {
            return mods.isEmpty ? "None" : mods
        }
        return "\(mods)\(key.uppercased())"
    }
}

public enum TapBinding: Codable, Sendable, Equatable {
    case none
    case shortcut(KeyCombo)
    case toggle(first: KeyCombo, second: KeyCombo)

    private enum CodingKeys: String, CodingKey {
        case type
        case key
        case modifiers
        case first
        case second
    }

    private enum BindingType: String, Codable {
        case none
        case shortcut
        case toggle
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decodeIfPresent(BindingType.self, forKey: .type) ?? .none
        switch type {
        case .none:
            self = .none
        case .shortcut:
            let key = try container.decode(String.self, forKey: .key)
            let modifiers = try container.decodeIfPresent([KeyModifier].self, forKey: .modifiers) ?? []
            self = .shortcut(KeyCombo(key: key, modifiers: modifiers))
        case .toggle:
            let first = try container.decode(KeyCombo.self, forKey: .first)
            let second = try container.decode(KeyCombo.self, forKey: .second)
            self = .toggle(first: first, second: second)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .none:
            try container.encode(BindingType.none, forKey: .type)
        case .shortcut(let combo):
            try container.encode(BindingType.shortcut, forKey: .type)
            try container.encode(combo.key, forKey: .key)
            try container.encode(combo.modifiers, forKey: .modifiers)
        case .toggle(let first, let second):
            try container.encode(BindingType.toggle, forKey: .type)
            try container.encode(first, forKey: .first)
            try container.encode(second, forKey: .second)
        }
    }

    public var displayString: String {
        switch self {
        case .none:
            return "Disabled"
        case .shortcut(let combo):
            return combo.displayString
        case .toggle(let first, let second):
            return "\(first.displayString) ↔ \(second.displayString)"
        }
    }
}

public struct TapBindingsConfig: Codable, Sendable, Equatable {
    public var twoFingerTap: TapBinding
    public var threeFingerTap: TapBinding
    public var fourFingerTap: TapBinding

    public static let `default` = TapBindingsConfig(
        twoFingerTap: .toggle(
            first: KeyCombo(key: "e"),
            second: KeyCombo(key: "b")
        ),
        threeFingerTap: .shortcut(KeyCombo(key: "z", modifiers: [.cmd])),
        fourFingerTap: .shortcut(KeyCombo(key: "z", modifiers: [.cmd, .shift]))
    )

    public init(
        twoFingerTap: TapBinding = Self.default.twoFingerTap,
        threeFingerTap: TapBinding = Self.default.threeFingerTap,
        fourFingerTap: TapBinding = Self.default.fourFingerTap
    ) {
        self.twoFingerTap = twoFingerTap
        self.threeFingerTap = threeFingerTap
        self.fourFingerTap = fourFingerTap
    }

    public func binding(forFingerCount count: Int) -> TapBinding {
        switch count {
        case 2: return twoFingerTap
        case 3: return threeFingerTap
        case 4: return fourFingerTap
        default: return .none
        }
    }
}

// MARK: - Edge Sliders

public struct EdgeSliderSideConfig: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var upCombo: KeyCombo
    public var downCombo: KeyCombo
    public var label: String

    public init(enabled: Bool, upCombo: KeyCombo, downCombo: KeyCombo, label: String) {
        self.enabled = enabled
        self.upCombo = upCombo
        self.downCombo = downCombo
        self.label = label
    }

    public static let brushSize = EdgeSliderSideConfig(
        enabled: true,
        upCombo: KeyCombo(key: "]"),
        downCombo: KeyCombo(key: "["),
        label: "Brush Size"
    )

    public static let disabledZoomSteps = EdgeSliderSideConfig(
        enabled: false,
        upCombo: KeyCombo(key: "="),
        downCombo: KeyCombo(key: "-"),
        label: "Zoom Steps"
    )
}

public struct EdgeSlidersConfig: Codable, Sendable, Equatable {
    public var left: EdgeSliderSideConfig
    public var right: EdgeSliderSideConfig
    public var edgeZoneWidth: Double
    public var activationDeadzone: Double
    public var stepDistance: Double

    public static let `default` = EdgeSlidersConfig(
        left: .brushSize,
        right: .disabledZoomSteps,
        edgeZoneWidth: 0.12,
        activationDeadzone: 0.025,
        stepDistance: 0.032
    )

    public init(
        left: EdgeSliderSideConfig = Self.default.left,
        right: EdgeSliderSideConfig = Self.default.right,
        edgeZoneWidth: Double = Self.default.edgeZoneWidth,
        activationDeadzone: Double = Self.default.activationDeadzone,
        stepDistance: Double = Self.default.stepDistance
    ) {
        self.left = left
        self.right = right
        self.edgeZoneWidth = edgeZoneWidth
        self.activationDeadzone = activationDeadzone
        self.stepDistance = stepDistance
    }

    public func validated() -> EdgeSlidersConfig {
        var copy = self
        copy.edgeZoneWidth = max(0.05, min(0.25, copy.edgeZoneWidth))
        copy.activationDeadzone = max(0.008, min(0.10, copy.activationDeadzone))
        copy.stepDistance = max(0.008, min(0.15, copy.stepDistance))
        return copy
    }
}

// MARK: - Quick-Pinch Snap-to-Fit

public enum QuickPinchAction: String, Codable, Sendable, Equatable, CaseIterable {
    case disabled
    case fitScreen
    case resetRotation
    case fitAndResetRotation

    public var displayTitle: String {
        switch self {
        case .disabled: return "Disabled"
        case .fitScreen: return "Fit Canvas to Screen (⌘0)"
        case .resetRotation: return "Reset Rotation (⌥⌘0)"
        case .fitAndResetRotation: return "Fit Screen + Reset Rotation (⌘0, ⌥⌘0)"
        }
    }

    public var keyCombos: [KeyCombo] {
        switch self {
        case .disabled:
            return []
        case .fitScreen:
            return [KeyCombo(key: "0", modifiers: [.cmd])]
        case .resetRotation:
            return [KeyCombo(key: "0", modifiers: [.cmd, .alt])]
        case .fitAndResetRotation:
            return [
                KeyCombo(key: "0", modifiers: [.cmd]),
                KeyCombo(key: "0", modifiers: [.cmd, .alt])
            ]
        }
    }
}

public struct QuickPinchConfig: Codable, Sendable, Equatable {
    public var action: QuickPinchAction
    public var minPinchDelta: Double
    public var maxDurationMs: Int

    public static let `default` = QuickPinchConfig(
        action: .fitAndResetRotation,
        minPinchDelta: 0.14,
        maxDurationMs: 220
    )

    public init(
        action: QuickPinchAction = Self.default.action,
        minPinchDelta: Double = Self.default.minPinchDelta,
        maxDurationMs: Int = Self.default.maxDurationMs
    ) {
        self.action = action
        self.minPinchDelta = minPinchDelta
        self.maxDurationMs = maxDurationMs
    }

    public func validated() -> QuickPinchConfig {
        var copy = self
        copy.minPinchDelta = max(0.05, min(0.45, copy.minPinchDelta))
        copy.maxDurationMs = max(100, min(500, copy.maxDurationMs))
        return copy
    }
}

// MARK: - Trackpad Corner Tap Zones

public enum TrackpadCorner: String, Codable, Sendable, Equatable, CaseIterable {
    case topLeft = "Top-Left"
    case topRight = "Top-Right"
    case bottomLeft = "Bottom-Left"
    case bottomRight = "Bottom-Right"
}

public struct CornerTapsConfig: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var cornerZoneSize: Double
    public var topLeft: TapBinding
    public var topRight: TapBinding
    public var bottomLeft: TapBinding
    public var bottomRight: TapBinding

    public static let `default` = CornerTapsConfig(
        enabled: true,
        cornerZoneSize: 0.18,
        topLeft: .shortcut(KeyCombo(key: "h")),
        topRight: .shortcut(KeyCombo(key: "tab")),
        bottomLeft: .shortcut(KeyCombo(key: "0", modifiers: [.cmd, .alt])),
        bottomRight: .shortcut(KeyCombo(key: "0", modifiers: [.cmd]))
    )

    public init(
        enabled: Bool = Self.default.enabled,
        cornerZoneSize: Double = Self.default.cornerZoneSize,
        topLeft: TapBinding = Self.default.topLeft,
        topRight: TapBinding = Self.default.topRight,
        bottomLeft: TapBinding = Self.default.bottomLeft,
        bottomRight: TapBinding = Self.default.bottomRight
    ) {
        self.enabled = enabled
        self.cornerZoneSize = cornerZoneSize
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomLeft = bottomLeft
        self.bottomRight = bottomRight
    }

    public func binding(for corner: TrackpadCorner) -> TapBinding {
        switch corner {
        case .topLeft: return topLeft
        case .topRight: return topRight
        case .bottomLeft: return bottomLeft
        case .bottomRight: return bottomRight
        }
    }

    public func validated() -> CornerTapsConfig {
        var copy = self
        copy.cornerZoneSize = max(0.08, min(0.32, copy.cornerZoneSize))
        return copy
    }
}

// MARK: - 3-Finger Hold Temporary Modifier

public enum HoldModifierAction: String, Codable, Sendable, Equatable, CaseIterable {
    case disabled
    case eyedropperAlt
    case eyedropperI
    case temporaryEraser
    case straightLineShift

    public var displayTitle: String {
        switch self {
        case .disabled: return "Disabled"
        case .eyedropperAlt: return "Eyedropper (Hold ⌥ Option)"
        case .eyedropperI: return "Eyedropper (Hold I)"
        case .temporaryEraser: return "Temporary Eraser (Hold E)"
        case .straightLineShift: return "Straight Line / Constrain (Hold ⇧ Shift)"
        }
    }

    public var keyCombo: KeyCombo? {
        switch self {
        case .disabled: return nil
        case .eyedropperAlt: return KeyCombo(key: "", modifiers: [.alt])
        case .eyedropperI: return KeyCombo(key: "i")
        case .temporaryEraser: return KeyCombo(key: "e")
        case .straightLineShift: return KeyCombo(key: "", modifiers: [.shift])
        }
    }
}

public struct HoldModifierConfig: Codable, Sendable, Equatable {
    public var threeFingerHold: HoldModifierAction
    public var activationDelayMs: Int

    public static let `default` = HoldModifierConfig(
        threeFingerHold: .eyedropperAlt,
        activationDelayMs: 260
    )

    public init(
        threeFingerHold: HoldModifierAction = Self.default.threeFingerHold,
        activationDelayMs: Int = Self.default.activationDelayMs
    ) {
        self.threeFingerHold = threeFingerHold
        self.activationDelayMs = activationDelayMs
    }

    public func validated() -> HoldModifierConfig {
        var copy = self
        copy.activationDelayMs = max(180, min(600, copy.activationDelayMs))
        return copy
    }
}

// MARK: - Root Config

public struct TouchBridgeConfig: Codable, Sendable, Equatable {
    public var rebelleBundlePrefix: String
    public var deviceMode: TrackpadDeviceMode
    public var panDeadzone: Double
    public var zoomDeadzone: Double
    public var rotateDeadzoneDegrees: Double
    public var panSensitivity: Double
    public var zoomSensitivity: Double
    public var rotateSensitivity: Double
    public var rotateStyle: RotateStyle
    public var rotateCircularGain: Double
    public var rotateOrbitRadius: Double
    public var invertPanX: Bool
    public var invertPanY: Bool
    public var invertZoom: Bool
    public var invertRotate: Bool
    public var lockSingleGesturePerTouch: Bool
    public var restoreCursorOnRelease: Bool
    public var modeSwitchDeadzoneScale: Double
    public var staleFrameTimeoutMs: Int
    public var debugThrottleMs: Int
    public var tapMaxDurationMs: Int
    public var tapMaxMovement: Double
    public var tapBindings: TapBindingsConfig
    public var edgeSliders: EdgeSlidersConfig
    public var quickPinch: QuickPinchConfig
    public var cornerTaps: CornerTapsConfig
    public var holdModifier: HoldModifierConfig

    public var allowSimultaneousTransform: Bool {
        get { !lockSingleGesturePerTouch }
        set { lockSingleGesturePerTouch = !newValue }
    }

    public static let `default` = TouchBridgeConfig(
        rebelleBundlePrefix: "com.escapemotions.rebelle",
        deviceMode: .external,
        panDeadzone: 0.014,
        zoomDeadzone: 0.018,
        rotateDeadzoneDegrees: 3.5,
        panSensitivity: 1400.0,
        zoomSensitivity: 1200.0,
        rotateSensitivity: 6.0,
        rotateStyle: .horizontal,
        rotateCircularGain: 1.0,
        rotateOrbitRadius: 220.0,
        invertPanX: false,
        invertPanY: false,
        invertZoom: false,
        invertRotate: false,
        lockSingleGesturePerTouch: true,
        restoreCursorOnRelease: true,
        modeSwitchDeadzoneScale: 1.35,
        staleFrameTimeoutMs: 350,
        debugThrottleMs: 60,
        tapMaxDurationMs: 240,
        tapMaxMovement: 0.025,
        tapBindings: .default,
        edgeSliders: .default,
        quickPinch: .default,
        cornerTaps: .default,
        holdModifier: .default
    )

    public init(
        rebelleBundlePrefix: String = Self.default.rebelleBundlePrefix,
        deviceMode: TrackpadDeviceMode = Self.default.deviceMode,
        panDeadzone: Double = Self.default.panDeadzone,
        zoomDeadzone: Double = Self.default.zoomDeadzone,
        rotateDeadzoneDegrees: Double = Self.default.rotateDeadzoneDegrees,
        panSensitivity: Double = Self.default.panSensitivity,
        zoomSensitivity: Double = Self.default.zoomSensitivity,
        rotateSensitivity: Double = Self.default.rotateSensitivity,
        rotateStyle: RotateStyle = Self.default.rotateStyle,
        rotateCircularGain: Double = Self.default.rotateCircularGain,
        rotateOrbitRadius: Double = Self.default.rotateOrbitRadius,
        invertPanX: Bool = Self.default.invertPanX,
        invertPanY: Bool = Self.default.invertPanY,
        invertZoom: Bool = Self.default.invertZoom,
        invertRotate: Bool = Self.default.invertRotate,
        lockSingleGesturePerTouch: Bool = Self.default.lockSingleGesturePerTouch,
        restoreCursorOnRelease: Bool = Self.default.restoreCursorOnRelease,
        modeSwitchDeadzoneScale: Double = Self.default.modeSwitchDeadzoneScale,
        staleFrameTimeoutMs: Int = Self.default.staleFrameTimeoutMs,
        debugThrottleMs: Int = Self.default.debugThrottleMs,
        tapMaxDurationMs: Int = Self.default.tapMaxDurationMs,
        tapMaxMovement: Double = Self.default.tapMaxMovement,
        tapBindings: TapBindingsConfig = Self.default.tapBindings,
        edgeSliders: EdgeSlidersConfig = Self.default.edgeSliders,
        quickPinch: QuickPinchConfig = Self.default.quickPinch,
        cornerTaps: CornerTapsConfig = Self.default.cornerTaps,
        holdModifier: HoldModifierConfig = Self.default.holdModifier
    ) {
        self.rebelleBundlePrefix = rebelleBundlePrefix
        self.deviceMode = deviceMode
        self.panDeadzone = panDeadzone
        self.zoomDeadzone = zoomDeadzone
        self.rotateDeadzoneDegrees = rotateDeadzoneDegrees
        self.panSensitivity = panSensitivity
        self.zoomSensitivity = zoomSensitivity
        self.rotateSensitivity = rotateSensitivity
        self.rotateStyle = rotateStyle
        self.rotateCircularGain = rotateCircularGain
        self.rotateOrbitRadius = rotateOrbitRadius
        self.invertPanX = invertPanX
        self.invertPanY = invertPanY
        self.invertZoom = invertZoom
        self.invertRotate = invertRotate
        self.lockSingleGesturePerTouch = lockSingleGesturePerTouch
        self.restoreCursorOnRelease = restoreCursorOnRelease
        self.modeSwitchDeadzoneScale = modeSwitchDeadzoneScale
        self.staleFrameTimeoutMs = staleFrameTimeoutMs
        self.debugThrottleMs = debugThrottleMs
        self.tapMaxDurationMs = tapMaxDurationMs
        self.tapMaxMovement = tapMaxMovement
        self.tapBindings = tapBindings
        self.edgeSliders = edgeSliders
        self.quickPinch = quickPinch
        self.cornerTaps = cornerTaps
        self.holdModifier = holdModifier
    }

    private enum CodingKeys: String, CodingKey {
        case rebelleBundlePrefix
        case deviceMode
        case panDeadzone
        case zoomDeadzone
        case rotateDeadzoneDegrees
        case panSensitivity
        case zoomSensitivity
        case rotateSensitivity
        case rotateStyle
        case rotateCircularGain
        case rotateOrbitRadius
        case invertPanX
        case invertPanY
        case invertZoom
        case invertRotate
        case lockSingleGesturePerTouch
        case allowSimultaneousTransform
        case restoreCursorOnRelease
        case modeSwitchDeadzoneScale
        case staleFrameTimeoutMs
        case debugThrottleMs
        case tapMaxDurationMs
        case tapMaxMovement
        case tapBindings
        case edgeSliders
        case quickPinch
        case cornerTaps
        case holdModifier
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let d = TouchBridgeConfig.default

        self.rebelleBundlePrefix = try container.decodeIfPresent(String.self, forKey: .rebelleBundlePrefix) ?? d.rebelleBundlePrefix
        self.deviceMode = try container.decodeIfPresent(TrackpadDeviceMode.self, forKey: .deviceMode) ?? d.deviceMode
        self.panDeadzone = try container.decodeIfPresent(Double.self, forKey: .panDeadzone) ?? d.panDeadzone
        self.zoomDeadzone = try container.decodeIfPresent(Double.self, forKey: .zoomDeadzone) ?? d.zoomDeadzone
        self.rotateDeadzoneDegrees = try container.decodeIfPresent(Double.self, forKey: .rotateDeadzoneDegrees) ?? d.rotateDeadzoneDegrees
        self.panSensitivity = try container.decodeIfPresent(Double.self, forKey: .panSensitivity) ?? d.panSensitivity
        self.zoomSensitivity = try container.decodeIfPresent(Double.self, forKey: .zoomSensitivity) ?? d.zoomSensitivity
        self.rotateSensitivity = try container.decodeIfPresent(Double.self, forKey: .rotateSensitivity) ?? d.rotateSensitivity
        self.rotateStyle = try container.decodeIfPresent(RotateStyle.self, forKey: .rotateStyle) ?? d.rotateStyle
        self.rotateCircularGain = try container.decodeIfPresent(Double.self, forKey: .rotateCircularGain) ?? d.rotateCircularGain
        self.rotateOrbitRadius = try container.decodeIfPresent(Double.self, forKey: .rotateOrbitRadius) ?? d.rotateOrbitRadius
        self.invertPanX = try container.decodeIfPresent(Bool.self, forKey: .invertPanX) ?? d.invertPanX
        self.invertPanY = try container.decodeIfPresent(Bool.self, forKey: .invertPanY) ?? d.invertPanY
        self.invertZoom = try container.decodeIfPresent(Bool.self, forKey: .invertZoom) ?? d.invertZoom
        self.invertRotate = try container.decodeIfPresent(Bool.self, forKey: .invertRotate) ?? d.invertRotate

        if let lockSingle = try container.decodeIfPresent(Bool.self, forKey: .lockSingleGesturePerTouch) {
            self.lockSingleGesturePerTouch = lockSingle
        } else if let allowSim = try container.decodeIfPresent(Bool.self, forKey: .allowSimultaneousTransform) {
            self.lockSingleGesturePerTouch = !allowSim
        } else {
            self.lockSingleGesturePerTouch = d.lockSingleGesturePerTouch
        }

        self.restoreCursorOnRelease = try container.decodeIfPresent(Bool.self, forKey: .restoreCursorOnRelease) ?? d.restoreCursorOnRelease
        self.modeSwitchDeadzoneScale = try container.decodeIfPresent(Double.self, forKey: .modeSwitchDeadzoneScale) ?? d.modeSwitchDeadzoneScale
        self.staleFrameTimeoutMs = try container.decodeIfPresent(Int.self, forKey: .staleFrameTimeoutMs) ?? d.staleFrameTimeoutMs
        self.debugThrottleMs = try container.decodeIfPresent(Int.self, forKey: .debugThrottleMs) ?? d.debugThrottleMs
        self.tapMaxDurationMs = try container.decodeIfPresent(Int.self, forKey: .tapMaxDurationMs) ?? d.tapMaxDurationMs
        self.tapMaxMovement = try container.decodeIfPresent(Double.self, forKey: .tapMaxMovement) ?? d.tapMaxMovement
        self.tapBindings = try container.decodeIfPresent(TapBindingsConfig.self, forKey: .tapBindings) ?? d.tapBindings
        self.edgeSliders = try container.decodeIfPresent(EdgeSlidersConfig.self, forKey: .edgeSliders) ?? d.edgeSliders
        self.quickPinch = try container.decodeIfPresent(QuickPinchConfig.self, forKey: .quickPinch) ?? d.quickPinch
        self.cornerTaps = try container.decodeIfPresent(CornerTapsConfig.self, forKey: .cornerTaps) ?? d.cornerTaps
        self.holdModifier = try container.decodeIfPresent(HoldModifierConfig.self, forKey: .holdModifier) ?? d.holdModifier
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(rebelleBundlePrefix, forKey: .rebelleBundlePrefix)
        try container.encode(deviceMode, forKey: .deviceMode)
        try container.encode(panDeadzone, forKey: .panDeadzone)
        try container.encode(zoomDeadzone, forKey: .zoomDeadzone)
        try container.encode(rotateDeadzoneDegrees, forKey: .rotateDeadzoneDegrees)
        try container.encode(panSensitivity, forKey: .panSensitivity)
        try container.encode(zoomSensitivity, forKey: .zoomSensitivity)
        try container.encode(rotateSensitivity, forKey: .rotateSensitivity)
        try container.encode(rotateStyle, forKey: .rotateStyle)
        try container.encode(rotateCircularGain, forKey: .rotateCircularGain)
        try container.encode(rotateOrbitRadius, forKey: .rotateOrbitRadius)
        try container.encode(invertPanX, forKey: .invertPanX)
        try container.encode(invertPanY, forKey: .invertPanY)
        try container.encode(invertZoom, forKey: .invertZoom)
        try container.encode(invertRotate, forKey: .invertRotate)
        try container.encode(lockSingleGesturePerTouch, forKey: .lockSingleGesturePerTouch)
        try container.encode(restoreCursorOnRelease, forKey: .restoreCursorOnRelease)
        try container.encode(modeSwitchDeadzoneScale, forKey: .modeSwitchDeadzoneScale)
        try container.encode(staleFrameTimeoutMs, forKey: .staleFrameTimeoutMs)
        try container.encode(debugThrottleMs, forKey: .debugThrottleMs)
        try container.encode(tapMaxDurationMs, forKey: .tapMaxDurationMs)
        try container.encode(tapMaxMovement, forKey: .tapMaxMovement)
        try container.encode(tapBindings, forKey: .tapBindings)
        try container.encode(edgeSliders, forKey: .edgeSliders)
        try container.encode(quickPinch, forKey: .quickPinch)
        try container.encode(cornerTaps, forKey: .cornerTaps)
        try container.encode(holdModifier, forKey: .holdModifier)
    }

    public func validated() -> TouchBridgeConfig {
        var copy = self
        if copy.rebelleBundlePrefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            copy.rebelleBundlePrefix = TouchBridgeConfig.default.rebelleBundlePrefix
        }
        copy.panDeadzone = max(0.0005, copy.panDeadzone)
        copy.zoomDeadzone = max(0.0005, copy.zoomDeadzone)
        copy.rotateDeadzoneDegrees = max(0.25, copy.rotateDeadzoneDegrees)
        copy.panSensitivity = max(1.0, copy.panSensitivity)
        copy.zoomSensitivity = max(1.0, copy.zoomSensitivity)
        copy.rotateSensitivity = max(0.1, copy.rotateSensitivity)
        copy.rotateCircularGain = max(0.05, copy.rotateCircularGain)
        copy.rotateOrbitRadius = max(40.0, min(600.0, copy.rotateOrbitRadius))
        copy.modeSwitchDeadzoneScale = max(1.0, copy.modeSwitchDeadzoneScale)
        copy.staleFrameTimeoutMs = max(50, copy.staleFrameTimeoutMs)
        copy.debugThrottleMs = max(0, copy.debugThrottleMs)
        copy.tapMaxDurationMs = max(80, min(600, copy.tapMaxDurationMs))
        copy.tapMaxMovement = max(0.004, min(0.15, copy.tapMaxMovement))
        copy.edgeSliders = copy.edgeSliders.validated()
        copy.quickPinch = copy.quickPinch.validated()
        copy.cornerTaps = copy.cornerTaps.validated()
        copy.holdModifier = copy.holdModifier.validated()
        return copy
    }

    public func matchesBundleIdentifier(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else {
            return false
        }
        let prefix = rebelleBundlePrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prefix.isEmpty else {
            return false
        }
        return bundleIdentifier.lowercased().hasPrefix(prefix.lowercased())
    }

    public static var defaultConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("rebelle-touch", isDirectory: true)
            .appendingPathComponent("config.json", isDirectory: false)
    }

    public static func load(from url: URL) throws -> TouchBridgeConfig {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        return try decoder.decode(TouchBridgeConfig.self, from: data).validated()
    }

    public func save(to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try validated().prettyJSONData()
        try data.write(to: url, options: .atomic)
    }

    public func prettyJSONData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
