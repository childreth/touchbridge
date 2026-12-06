import AppKit
import Foundation
import TouchBridgeCore
import TouchBridgeRuntime

private func writeDefaultConfig(to url: URL) throws {
    try TouchBridgeConfig.default.save(to: url)
    print("Wrote default configuration to \(url.path)")
}

private func printPermissionsStatus() -> Bool {
    let status = PermissionStatus.current()
    print("macOS Permissions Status (for current host terminal/binary):")
    print("  Accessibility (AXIsProcessTrusted):         \(status.accessibility ? "GRANTED" : "MISSING")")
    print("  Input Monitoring (Listen Event Access):     \(status.inputMonitoring ? "GRANTED" : "MISSING")")
    print("  Synthetic Input (Post Event Access):        \(status.postEvents ? "GRANTED" : "MISSING")")

    if !status.allGranted {
        print("""

        To grant permissions:
          1. Open System Settings -> Privacy & Security -> Device Control / Accessibility
             and enable your terminal app (or TouchBridge.app).
          2. Open System Settings -> Privacy & Security -> Input Monitoring
             and enable your terminal app (or TouchBridge.app).
          3. Restart the app if macOS prompts you to apply the change.
        """)
    }
    return status.allGranted
}

@MainActor
func runCLI() -> Int32 {
    setbuf(stdout, nil)

    let options: CLIOptions
    do {
        options = try CLIOptions.parse(CommandLine.arguments)
    } catch {
        fputs("Error: \(error)\n", stderr)
        return 2
    }

    if options.showHelp {
        print(CLIOptions.usageText)
        return 0
    }

    if options.showVersion {
        print("touchbridge \(CLIOptions.version)")
        return 0
    }

    if options.listDevices {
        let devices = TrackpadDeviceManager.shared.listDevices()
        if devices.isEmpty {
            print("No Apple multitouch trackpads detected.")
            return 1
        }
        print("Connected Apple Multitouch Trackpads (\(devices.count)):")
        for (idx, dev) in devices.enumerated() {
            print("  [\(idx)] \(dev)")
        }
        return 0
    }

    if options.writeDefaultConfig {
        do {
            try writeDefaultConfig(to: options.configURL)
            return 0
        } catch {
            fputs("Error writing config: \(error)\n", stderr)
            return 1
        }
    }

    if options.checkPermissions {
        return printPermissionsStatus() ? 0 : 1
    }

    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)

    let engine = BridgeEngine(
        options: BridgeEngine.RuntimeOptions(
            configURL: options.configURL,
            deviceSelectionOverride: options.deviceSelectionOverride,
            debug: options.debug,
            dryRun: options.dryRun,
            noSuppress: options.noSuppress,
            consoleLogging: true,
            installSignalHandlers: true
        )
    )

    guard engine.start() else {
        print("[ERROR] Grant Accessibility + Input Monitoring to your terminal app, or run with --dry-run --no-suppress.")
        return 1
    }

    print("[BRIDGE] Listening for gestures & multi-finger taps. Press Ctrl+C to quit.")
    app.run()
    engine.stop()
    return 0
}

exit(runCLI())
