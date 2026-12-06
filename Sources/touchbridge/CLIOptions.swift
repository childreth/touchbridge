import Foundation
import TouchBridgeCore

struct CLIOptions: Sendable {
    var debug: Bool = false
    var dryRun: Bool = false
    var noSuppress: Bool = false
    var deviceSelectionOverride: TrackpadDeviceMode?
    var listDevices: Bool = false
    var configURL: URL = TouchBridgeConfig.defaultConfigURL
    var writeDefaultConfig: Bool = false
    var checkPermissions: Bool = false
    var showHelp: Bool = false
    var showVersion: Bool = false

    static let version = "0.2.0"

    static func parse(_ arguments: [String]) throws -> CLIOptions {
        var options = CLIOptions()
        var index = 1

        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--debug", "-d":
                options.debug = true
            case "--dry-run":
                options.dryRun = true
            case "--no-suppress":
                options.noSuppress = true
            case "--list-devices":
                options.listDevices = true
            case "--device":
                index += 1
                guard index < arguments.count else {
                    throw CLIError.missingValue(arg)
                }
                guard let parsed = TrackpadDeviceMode(rawValue: arguments[index].lowercased()) else {
                    throw CLIError.unknownArgument("--device \(arguments[index]) (expected: all, external, or builtin)")
                }
                options.deviceSelectionOverride = parsed
            case "--write-default-config":
                options.writeDefaultConfig = true
            case "--check-permissions":
                options.checkPermissions = true
            case "--help", "-h":
                options.showHelp = true
            case "--version", "-v":
                options.showVersion = true
            case "--config", "-c":
                index += 1
                guard index < arguments.count else {
                    throw CLIError.missingValue(arg)
                }
                let rawPath = arguments[index]
                let expanded = NSString(string: rawPath).expandingTildeInPath
                options.configURL = URL(fileURLWithPath: expanded)
            default:
                throw CLIError.unknownArgument(arg)
            }
            index += 1
        }
        return options
    }

    static var usageText: String {
        """
        touchbridge \(version) — Rebelle Multi-Touch Gesture Bridge (macOS)

        Reads raw multi-touch coordinates from an Apple Magic Trackpad and
        synthesizes Pan (Space+drag), Zoom (Z+drag), Rotate (R+drag), and
        customizable 2/3/4-finger tap shortcuts when Rebelle is frontmost.

        USAGE:
          touchbridge [OPTIONS]

        OPTIONS:
          -d, --debug                Print throttled gesture, tap & focus telemetry
              --dry-run              Track touches and classify gestures without
                                     synthesizing key/mouse events
              --no-suppress          Do not suppress native scroll/gesture events
              --device <mode>        Override config deviceMode: external, all, or builtin
              --list-devices         List connected Apple multitouch trackpads and exit
          -c, --config <path>        Path to config.json
                                     (default: ~/.config/rebelle-touch/config.json)
              --write-default-config Write default config.json and exit
              --check-permissions    Check Accessibility & Input Monitoring status
          -v, --version              Show version and exit
          -h, --help                 Show this help message and exit

        HOT RELOAD:
          Edits to config.json reload automatically, or send SIGUSR1:
            kill -USR1 <pid>
        """
    }
}

enum CLIError: Error, CustomStringConvertible {
    case missingValue(String)
    case unknownArgument(String)

    var description: String {
        switch self {
        case .missingValue(let flag):
            return "Missing value for option '\(flag)'. Run with --help for usage."
        case .unknownArgument(let arg):
            return "Unknown argument '\(arg)'. Run with --help for usage."
        }
    }
}
