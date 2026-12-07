import CoreGraphics
import Foundation
import TouchBridgeCore

public enum KeyCodeMap {
    public static func keyCode(for keyName: String) -> CGKeyCode? {
        switch keyName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "a": return 0x00
        case "s": return 0x01
        case "d": return 0x02
        case "f": return 0x03
        case "h": return 0x04
        case "g": return 0x05
        case "z": return 0x06
        case "x": return 0x07
        case "c": return 0x08
        case "v": return 0x09
        case "b": return 0x0B
        case "q": return 0x0C
        case "w": return 0x0D
        case "e": return 0x0E
        case "r": return 0x0F
        case "y": return 0x10
        case "t": return 0x11
        case "1": return 0x12
        case "2": return 0x13
        case "3": return 0x14
        case "4": return 0x15
        case "6": return 0x16
        case "5": return 0x17
        case "=", "equal", "plus": return 0x18
        case "9": return 0x19
        case "7": return 0x1A
        case "-", "minus": return 0x1B
        case "8": return 0x1C
        case "0": return 0x1D
        case "]", "rightbracket": return 0x1E
        case "o": return 0x1F
        case "u": return 0x20
        case "[", "leftbracket": return 0x21
        case "i": return 0x22
        case "p": return 0x23
        case "return", "enter": return 0x24
        case "l": return 0x25
        case "j": return 0x26
        case "'", "quote": return 0x27
        case "k": return 0x28
        case ";", "semicolon": return 0x29
        case "\\", "backslash": return 0x2A
        case ",", "comma": return 0x2B
        case "/", "slash": return 0x2C
        case "n": return 0x2D
        case "m": return 0x2E
        case ".", "period": return 0x2F
        case "tab": return 0x30
        case "space": return 0x31
        case "`", "grave": return 0x32
        case "delete", "backspace": return 0x33
        case "escape", "esc": return 0x35
        case "f1": return 0x7A
        case "f2": return 0x78
        case "f3": return 0x63
        case "f4": return 0x76
        case "f5": return 0x60
        case "f6": return 0x61
        case "f7": return 0x62
        case "f8": return 0x64
        case "f9": return 0x65
        case "f10": return 0x6D
        case "f11": return 0x67
        case "f12": return 0x6F
        case "left": return 0x7B
        case "right": return 0x7C
        case "down": return 0x7D
        case "up": return 0x7E
        default: return nil
        }
    }

    public static func eventFlags(for modifiers: [KeyModifier]) -> CGEventFlags {
        var flags: CGEventFlags = []
        for mod in modifiers {
            switch mod {
            case .cmd: flags.insert(.maskCommand)
            case .shift: flags.insert(.maskShift)
            case .alt: flags.insert(.maskAlternate)
            case .ctrl: flags.insert(.maskControl)
            }
        }
        return flags
    }

    public static func modifierKeyCode(for modifier: KeyModifier) -> CGKeyCode {
        switch modifier {
        case .cmd: return 0x37   // Left Command
        case .shift: return 0x38 // Left Shift
        case .alt: return 0x3A   // Left Option
        case .ctrl: return 0x3B  // Left Control
        }
    }
}
