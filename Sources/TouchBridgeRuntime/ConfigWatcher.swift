import Darwin
import Foundation
import TouchBridgeCore

public final class ConfigWatcher: @unchecked Sendable {
    private let configURL: URL
    private let queue = DispatchQueue(label: "touchbridge.config-watcher", qos: .utility)
    private let onReload: @Sendable (TouchBridgeConfig) -> Void
    private let logEnabled: Bool

    private var directorySource: DispatchSourceFileSystemObject?
    private var fileSource: DispatchSourceFileSystemObject?
    private var sigusr1Source: DispatchSourceSignal?
    private var debounceWorkItem: DispatchWorkItem?
    private var lastLoadedData: Data?

    public init(
        configURL: URL,
        logEnabled: Bool = true,
        onReload: @escaping @Sendable (TouchBridgeConfig) -> Void
    ) {
        self.configURL = configURL
        self.logEnabled = logEnabled
        self.onReload = onReload
    }

    public func loadInitialConfig() -> TouchBridgeConfig {
        guard FileManager.default.fileExists(atPath: configURL.path) else {
            if logEnabled {
                print("[CONFIG] No config file at \(configURL.path); using built-in defaults.")
            }
            return .default
        }
        do {
            let data = try Data(contentsOf: configURL)
            let config = try JSONDecoder().decode(TouchBridgeConfig.self, from: data).validated()
            queue.sync {
                lastLoadedData = data
            }
            if logEnabled {
                print("[CONFIG] Loaded \(configURL.path)")
            }
            return config
        } catch {
            if logEnabled {
                print("[CONFIG] Failed to parse \(configURL.path): \(error). Using defaults.")
            }
            return .default
        }
    }

    public func recordSavedData(_ data: Data) {
        queue.async { [weak self] in
            self?.lastLoadedData = data
        }
    }

    public func startWatching(installSignalHandler: Bool = true) {
        queue.async { [weak self] in
            guard let self else { return }
            if installSignalHandler {
                self.setupSignalWatcherLocked()
            }
            self.setupDirectoryWatcherLocked()
            self.setupFileWatcherLocked()
        }
    }

    public func stop() {
        queue.sync {
            debounceWorkItem?.cancel()
            debounceWorkItem = nil
            fileSource?.cancel()
            fileSource = nil
            directorySource?.cancel()
            directorySource = nil
            sigusr1Source?.cancel()
            sigusr1Source = nil
        }
    }

    private func setupSignalWatcherLocked() {
        signal(SIGUSR1, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: queue)
        source.setEventHandler { [weak self] in
            self?.reloadNowLocked(trigger: "SIGUSR1", force: true)
        }
        source.resume()
        sigusr1Source = source
    }

    private func setupDirectoryWatcherLocked() {
        directorySource?.cancel()
        directorySource = nil

        let dirURL = configURL.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: dirURL.path) else { return }

        let fd = open(dirURL.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend],
            queue: queue
        )
        source.setEventHandler { [weak self] in
            self?.scheduleReloadLocked()
        }
        source.setCancelHandler { [fd] in
            close(fd)
        }
        source.resume()
        directorySource = source
    }

    private func setupFileWatcherLocked() {
        fileSource?.cancel()
        fileSource = nil

        guard FileManager.default.fileExists(atPath: configURL.path) else { return }
        let fd = open(configURL.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib],
            queue: queue
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let flags = source.data
            if flags.contains(.delete) || flags.contains(.rename) {
                self.setupFileWatcherLocked()
            }
            self.scheduleReloadLocked()
        }
        source.setCancelHandler { [fd] in
            close(fd)
        }
        source.resume()
        fileSource = source
    }

    private func scheduleReloadLocked() {
        debounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.reloadNowLocked(trigger: "file-watch", force: false)
        }
        debounceWorkItem = item
        queue.asyncAfter(deadline: .now() + .milliseconds(150), execute: item)
    }

    private func reloadNowLocked(trigger: String, force: Bool) {
        guard FileManager.default.fileExists(atPath: configURL.path) else {
            if force && logEnabled {
                print("[CONFIG] Reload (\(trigger)): \(configURL.path) does not exist; keeping current config.")
            }
            return
        }

        if fileSource == nil {
            setupFileWatcherLocked()
        }

        do {
            let data = try Data(contentsOf: configURL)
            if !force && data == lastLoadedData {
                return
            }
            let config = try JSONDecoder().decode(TouchBridgeConfig.self, from: data).validated()
            lastLoadedData = data
            if logEnabled {
                print("[CONFIG] Reloaded via \(trigger): \(configURL.path)")
            }
            onReload(config)
        } catch {
            if logEnabled {
                print("[CONFIG] Reload failed (\(trigger)): \(error). Keeping previous config.")
            }
        }
    }
}
