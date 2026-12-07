import Foundation
import TouchBridgeCore

enum TapPreset: String, CaseIterable, Identifiable {
    case disabled
    case toggleEraserBrush
    case toggleEraserPencil
    case undo
    case redo
    case fitScreen
    case resetRotation
    case flipHorizontal
    case toggleUI
    case brush
    case eraser
    case customShortcut
    case customToggle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .disabled: return "Disabled"
        case .toggleEraserBrush: return "Toggle Eraser ↔ Brush (E ↔ B)"
        case .toggleEraserPencil: return "Toggle Eraser ↔ Pencil (E ↔ P)"
        case .undo: return "Undo (⌘Z)"
        case .redo: return "Redo (⇧⌘Z)"
        case .fitScreen: return "Fit Canvas to Screen (⌘0)"
        case .resetRotation: return "Reset Rotation (⌥⌘0)"
        case .flipHorizontal: return "Flip Canvas Horizontal (H)"
        case .toggleUI: return "Hide / Show Panels (Tab)"
        case .brush: return "Brush Tool (B)"
        case .eraser: return "Eraser Tool (E)"
        case .customShortcut: return "Custom Shortcut…"
        case .customToggle: return "Custom Toggle…"
        }
    }

    var defaultBinding: TapBinding {
        switch self {
        case .disabled:
            return .none
        case .toggleEraserBrush:
            return .toggle(first: KeyCombo(key: "e"), second: KeyCombo(key: "b"))
        case .toggleEraserPencil:
            return .toggle(first: KeyCombo(key: "e"), second: KeyCombo(key: "p"))
        case .undo:
            return .shortcut(KeyCombo(key: "z", modifiers: [.cmd]))
        case .redo:
            return .shortcut(KeyCombo(key: "z", modifiers: [.cmd, .shift]))
        case .fitScreen:
            return .shortcut(KeyCombo(key: "0", modifiers: [.cmd]))
        case .resetRotation:
            return .shortcut(KeyCombo(key: "0", modifiers: [.cmd, .alt]))
        case .flipHorizontal:
            return .shortcut(KeyCombo(key: "h"))
        case .toggleUI:
            return .shortcut(KeyCombo(key: "tab"))
        case .brush:
            return .shortcut(KeyCombo(key: "b"))
        case .eraser:
            return .shortcut(KeyCombo(key: "e"))
        case .customShortcut:
            return .shortcut(KeyCombo(key: "z", modifiers: [.cmd]))
        case .customToggle:
            return .toggle(first: KeyCombo(key: "e"), second: KeyCombo(key: "b"))
        }
    }

    static func matching(_ binding: TapBinding) -> TapPreset {
        for preset in allCases where preset != .customShortcut && preset != .customToggle {
            if preset.defaultBinding == binding {
                return preset
            }
        }
        switch binding {
        case .none: return .disabled
        case .shortcut: return .customShortcut
        case .toggle: return .customToggle
        }
    }
}

enum EdgeSliderPreset: String, CaseIterable, Identifiable {
    case disabled
    case brushSize
    case zoomSteps
    case opacityShiftBrackets

    var id: String { rawValue }

    var title: String {
        switch self {
        case .disabled: return "Disabled"
        case .brushSize: return "Brush Size ([ / ])"
        case .zoomSteps: return "Zoom Steps (− / =)"
        case .opacityShiftBrackets: return "Shift + [ / ] (Custom)"
        }
    }

    var config: EdgeSliderSideConfig {
        switch self {
        case .disabled:
            return EdgeSliderSideConfig(enabled: false, upCombo: KeyCombo(key: "]"), downCombo: KeyCombo(key: "["), label: "Disabled")
        case .brushSize:
            return .brushSize
        case .zoomSteps:
            return EdgeSliderSideConfig(enabled: true, upCombo: KeyCombo(key: "="), downCombo: KeyCombo(key: "-"), label: "Zoom")
        case .opacityShiftBrackets:
            return EdgeSliderSideConfig(
                enabled: true,
                upCombo: KeyCombo(key: "]", modifiers: [.shift]),
                downCombo: KeyCombo(key: "[", modifiers: [.shift]),
                label: "Opacity"
            )
        }
    }

    static func matching(_ side: EdgeSliderSideConfig) -> EdgeSliderPreset {
        guard side.enabled else { return .disabled }
        if side.upCombo == KeyCombo(key: "]") && side.downCombo == KeyCombo(key: "[") {
            return .brushSize
        }
        if side.upCombo == KeyCombo(key: "=") && side.downCombo == KeyCombo(key: "-") {
            return .zoomSteps
        }
        return .opacityShiftBrackets
    }
}
