import AppKit
import SwiftUI

@main
struct TouchBridgeApp: App {
    @State private var model: BridgeAppModel

    init() {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--render-screenshots"), idx + 1 < args.count {
            let outDir = URL(fileURLWithPath: args[idx + 1], isDirectory: true)
            NSApplication.shared.setActivationPolicy(.prohibited)
            Self.renderScreenshots(to: outDir)
            exit(0)
        }

        NSApplication.shared.setActivationPolicy(.accessory)
        _model = State(initialValue: BridgeAppModel(startEngine: true))
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(model: model)
        } label: {
            Image(systemName: model.menuBarSymbol)
        }
        .menuBarExtraStyle(.window)
    }

    @MainActor
    private static func renderScreenshots(to directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let previewModel = BridgeAppModel(startEngine: false)

        renderTab(.gestures, model: previewModel, to: directory.appendingPathComponent("screenshot-gestures.png"))
        renderTab(.taps, model: previewModel, to: directory.appendingPathComponent("screenshot-taps.png"))
        renderTab(.painting, model: previewModel, to: directory.appendingPathComponent("screenshot-painting.png"))
    }

    @MainActor
    private static func renderTab(_ tab: PopoverTab, model: BridgeAppModel, to url: URL) {
        let card = MenuBarPopoverView(model: model, initialTab: tab)
            .background(Color(nsColor: NSColor(calibratedRed: 0.14, green: 0.145, blue: 0.16, alpha: 1.0)))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )
            .padding(16)
            .background(Color(nsColor: NSColor(calibratedRed: 0.09, green: 0.095, blue: 0.11, alpha: 1.0)))
            .preferredColorScheme(.dark)

        let hosting = NSHostingView(rootView: card)
        hosting.appearance = NSAppearance(named: .darkAqua)
        let size = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = true
        window.contentView = hosting
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        // Force one brief RunLoop pass so SwiftUI's .onAppear hooks (e.g., TapPreset matching) execute.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        hosting.layoutSubtreeIfNeeded()

        let scale: CGFloat = 2.0
        let pixelW = Int(size.width * scale)
        let pixelH = Int(size.height * scale)

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return }

        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)

        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url, options: .atomic)
            print("Saved \(url.path) (\(pixelW)x\(pixelH))")
        }
    }
}
