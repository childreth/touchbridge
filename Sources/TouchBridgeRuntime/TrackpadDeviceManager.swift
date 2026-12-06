import CMultitouchBridge
import Darwin
import Foundation
import TouchBridgeCore
import os

public struct TrackpadDeviceInfo: Sendable, Equatable, Identifiable, CustomStringConvertible {
    public var id: UInt64 { deviceID }
    public let deviceID: UInt64
    public let isBuiltIn: Bool
    public let widthMM: Double
    public let heightMM: Double
    public let sensorCols: Int32
    public let sensorRows: Int32
    public let familyID: Int32

    public init(
        deviceID: UInt64,
        isBuiltIn: Bool,
        widthMM: Double,
        heightMM: Double,
        sensorCols: Int32,
        sensorRows: Int32,
        familyID: Int32
    ) {
        self.deviceID = deviceID
        self.isBuiltIn = isBuiltIn
        self.widthMM = widthMM
        self.heightMM = heightMM
        self.sensorCols = sensorCols
        self.sensorRows = sensorRows
        self.familyID = familyID
    }

    public var label: String {
        isBuiltIn ? "Built-in Trackpad" : "Magic Trackpad (External)"
    }

    public var description: String {
        String(
            format: "%@ | id=%llu | %.1f×%.1fmm | %dx%d sensors | family=%d",
            label, deviceID, widthMM, heightMM, sensorCols, sensorRows, familyID
        )
    }
}

/// Multi-device Apple MultitouchSupport manager using `MTDeviceCreateList()` so both
/// external Magic Trackpads and built-in MacBook trackpads are discovered and supported.
public final class TrackpadDeviceManager: @unchecked Sendable {
    public typealias FrameHandler = @Sendable (_ deviceID: UInt64, _ touches: [TouchPoint], _ timestamp: Double) -> Void

    private typealias MTDeviceCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
    private typealias MTDeviceIsBuiltInFn = @convention(c) (MTDeviceRef) -> Bool
    private typealias MTDeviceGetDeviceIDFn = @convention(c) (MTDeviceRef, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias MTDeviceGetFamilyIDFn = @convention(c) (MTDeviceRef, UnsafeMutablePointer<Int32>) -> Int32
    private typealias MTDeviceGetSensorDimensionsFn = @convention(c) (MTDeviceRef, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32
    private typealias MTDeviceGetSensorSurfaceDimensionsFn = @convention(c) (MTDeviceRef, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32
    private typealias MTRegisterContactFrameCallbackFn = @convention(c) (MTDeviceRef, MTFrameCallbackFunction) -> Void
    private typealias MTUnregisterContactFrameCallbackFn = @convention(c) (MTDeviceRef, MTFrameCallbackFunction) -> Void
    private typealias MTDeviceStartFn = @convention(c) (MTDeviceRef, Int32) -> Int32
    private typealias MTDeviceStopFn = @convention(c) (MTDeviceRef) -> Int32

    private struct Symbols {
        let createList: MTDeviceCreateListFn
        let isBuiltIn: MTDeviceIsBuiltInFn?
        let getDeviceID: MTDeviceGetDeviceIDFn?
        let getFamilyID: MTDeviceGetFamilyIDFn?
        let getSensorDimensions: MTDeviceGetSensorDimensionsFn?
        let getSurfaceDimensions: MTDeviceGetSensorSurfaceDimensionsFn?
        let registerCallback: MTRegisterContactFrameCallbackFn
        let unregisterCallback: MTUnregisterContactFrameCallbackFn
        let start: MTDeviceStartFn
        let stop: MTDeviceStopFn
    }

    private struct AttachedDevice {
        let ref: MTDeviceRef
        let info: TrackpadDeviceInfo
    }

    private struct State {
        var attached: [AttachedDevice] = []
        var deviceIDByPointer: [UInt: UInt64] = [:]
        var handler: FrameHandler?
    }

    public static let shared = TrackpadDeviceManager()

    private let symbols: Symbols?
    private let stateLock = OSAllocatedUnfairLock(uncheckedState: State())

    private init() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_LAZY) else {
            self.symbols = nil
            return
        }

        func load<T>(_ name: String, as type: T.Type) -> T? {
            guard let ptr = dlsym(handle, name) else { return nil }
            return unsafeBitCast(ptr, to: T.self)
        }

        guard let createList = load("MTDeviceCreateList", as: MTDeviceCreateListFn.self),
              let registerCallback = load("MTRegisterContactFrameCallback", as: MTRegisterContactFrameCallbackFn.self),
              let unregisterCallback = load("MTUnregisterContactFrameCallback", as: MTUnregisterContactFrameCallbackFn.self),
              let start = load("MTDeviceStart", as: MTDeviceStartFn.self),
              let stop = load("MTDeviceStop", as: MTDeviceStopFn.self) else {
            self.symbols = nil
            return
        }

        self.symbols = Symbols(
            createList: createList,
            isBuiltIn: load("MTDeviceIsBuiltIn", as: MTDeviceIsBuiltInFn.self),
            getDeviceID: load("MTDeviceGetDeviceID", as: MTDeviceGetDeviceIDFn.self),
            getFamilyID: load("MTDeviceGetFamilyID", as: MTDeviceGetFamilyIDFn.self),
            getSensorDimensions: load("MTDeviceGetSensorDimensions", as: MTDeviceGetSensorDimensionsFn.self),
            getSurfaceDimensions: load("MTDeviceGetSensorSurfaceDimensions", as: MTDeviceGetSensorSurfaceDimensionsFn.self),
            registerCallback: registerCallback,
            unregisterCallback: unregisterCallback,
            start: start,
            stop: stop
        )
    }

    public func listDevices() -> [TrackpadDeviceInfo] {
        guard let symbols else { return [] }
        let devices = enumerateRawDevices(symbols: symbols)
        let infos = devices.map(\.info)
        for device in devices {
            Unmanaged<AnyObject>.fromOpaque(device.ref).release()
        }
        return infos
    }

    @discardableResult
    public func startListening(selection: TrackpadDeviceMode, handler: @escaping FrameHandler) -> [TrackpadDeviceInfo] {
        stopListening()
        guard let symbols else { return [] }

        let allDevices = enumerateRawDevices(symbols: symbols)
        var selected: [AttachedDevice] = []
        for dev in allDevices {
            let keep: Bool
            switch selection {
            case .all:
                keep = true
            case .external:
                keep = !dev.info.isBuiltIn
            case .builtin:
                keep = dev.info.isBuiltIn
            }
            if keep {
                selected.append(dev)
            } else {
                Unmanaged<AnyObject>.fromOpaque(dev.ref).release()
            }
        }

        stateLock.withLockUnchecked { state in
            state.handler = handler
            state.attached = selected
            state.deviceIDByPointer = Dictionary(
                uniqueKeysWithValues: selected.map { (UInt(bitPattern: $0.ref), $0.info.deviceID) }
            )
        }

        for device in selected {
            symbols.registerCallback(device.ref, Self.contactFrameCallback)
            _ = symbols.start(device.ref, 0)
        }

        return selected.map(\.info)
    }

    public func stopListening() {
        guard let symbols else { return }
        let devicesToStop = stateLock.withLockUnchecked { state -> [AttachedDevice] in
            let current = state.attached
            state.attached = []
            state.deviceIDByPointer = [:]
            state.handler = nil
            return current
        }

        for device in devicesToStop {
            symbols.unregisterCallback(device.ref, Self.contactFrameCallback)
            _ = symbols.stop(device.ref)
            Unmanaged<AnyObject>.fromOpaque(device.ref).release()
        }
    }

    private func enumerateRawDevices(symbols: Symbols) -> [AttachedDevice] {
        guard let unmanagedList = symbols.createList() else { return [] }
        let array = unmanagedList.takeRetainedValue()
        let count = CFArrayGetCount(array)
        var results: [AttachedDevice] = []

        for index in 0..<count {
            guard let rawPtr = CFArrayGetValueAtIndex(array, index) else { continue }
            let retainedRef = Unmanaged<AnyObject>.fromOpaque(rawPtr).retain().toOpaque()

            var deviceID: UInt64 = UInt64(UInt(bitPattern: retainedRef))
            _ = symbols.getDeviceID?(retainedRef, &deviceID)

            var familyID: Int32 = 0
            _ = symbols.getFamilyID?(retainedRef, &familyID)

            var rows: Int32 = 0
            var cols: Int32 = 0
            _ = symbols.getSensorDimensions?(retainedRef, &rows, &cols)

            var widthHundredthsMM: Int32 = 0
            var heightHundredthsMM: Int32 = 0
            _ = symbols.getSurfaceDimensions?(retainedRef, &widthHundredthsMM, &heightHundredthsMM)

            let builtIn = symbols.isBuiltIn?(retainedRef) ?? false

            let info = TrackpadDeviceInfo(
                deviceID: deviceID,
                isBuiltIn: builtIn,
                widthMM: Double(widthHundredthsMM) / 100.0,
                heightMM: Double(heightHundredthsMM) / 100.0,
                sensorCols: cols,
                sensorRows: rows,
                familyID: familyID
            )
            results.append(AttachedDevice(ref: retainedRef, info: info))
        }

        return results
    }

    private static let contactFrameCallback: MTFrameCallbackFunction = { device, data, nFingers, _, _ in
        guard let device else { return 0 }
        let manager = TrackpadDeviceManager.shared
        let ptrKey = UInt(bitPattern: device)

        let (deviceID, handler) = manager.stateLock.withLockUnchecked { state -> (UInt64?, FrameHandler?) in
            (state.deviceIDByPointer[ptrKey], state.handler)
        }
        guard let deviceID, let handler else { return 0 }

        var points: [TouchPoint] = []
        if let data, nFingers > 0 {
            points.reserveCapacity(Int(nFingers))
            for i in 0..<Int(nFingers) {
                let touch = data[i]
                let id = touch.pathIndex
                let isTouching = (touch.state == MTTouchStateTouching.rawValue)
                points.append(
                    TouchPoint(
                        id: id,
                        x: Double(touch.normalizedVector.position.x),
                        y: Double(touch.normalizedVector.position.y),
                        isTouching: isTouching
                    )
                )
            }
        }

        let now = ProcessInfo.processInfo.systemUptime
        handler(deviceID, points, now)
        return 0
    }
}
