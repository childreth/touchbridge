import CoreGraphics
import Foundation
import os

public final class EventTapController: @unchecked Sendable {
    private struct SharedState {
        var isRebelleActive: Bool = false
        var shouldSuppressNativeEvents: Bool = false
        var suppressEnabled: Bool = true
        var tapPort: CFMachPort?
        var runLoop: CFRunLoop?
    }

    private static let rawGestureEventType: UInt32 = 29
    private static let rawFluidGestureEventType: UInt32 = 30

    private let stateLock: OSAllocatedUnfairLock<SharedState>
    private let onNonSyntheticMouseDown: @Sendable () -> Void
    private let onSuppressedEvent: (@Sendable (String) -> Void)?
    private var tapThread: Thread?

    public init(
        suppressEnabled: Bool,
        onNonSyntheticMouseDown: @escaping @Sendable () -> Void,
        onSuppressedEvent: (@Sendable (String) -> Void)? = nil
    ) {
        self.stateLock = OSAllocatedUnfairLock(
            uncheckedState: SharedState(suppressEnabled: suppressEnabled)
        )
        self.onNonSyntheticMouseDown = onNonSyntheticMouseDown
        self.onSuppressedEvent = onSuppressedEvent
    }

    public func updateState(isRebelleActive: Bool, shouldSuppressNativeEvents: Bool) {
        stateLock.withLockUnchecked { state in
            state.isRebelleActive = isRebelleActive
            state.shouldSuppressNativeEvents = shouldSuppressNativeEvents
        }
    }

    public func start() -> Bool {
        let readySemaphore = DispatchSemaphore(value: 0)
        let startedFlag = OSAllocatedUnfairLock(initialState: false)

        let thread = Thread { [weak self] in
            guard let self else {
                readySemaphore.signal()
                return
            }

            var eventMask: CGEventMask = 0
            eventMask |= (CGEventMask(1) << CGEventType.scrollWheel.rawValue)
            eventMask |= (CGEventMask(1) << CGEventType.mouseMoved.rawValue)
            eventMask |= (CGEventMask(1) << CGEventType.leftMouseDown.rawValue)
            eventMask |= (CGEventMask(1) << CGEventType.rightMouseDown.rawValue)
            eventMask |= (CGEventMask(1) << CGEventType.otherMouseDown.rawValue)
            eventMask |= (CGEventMask(1) << CGEventType.tabletPointer.rawValue)
            eventMask |= (CGEventMask(1) << Self.rawGestureEventType)
            eventMask |= (CGEventMask(1) << Self.rawFluidGestureEventType)

            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: eventMask,
                callback: Self.eventTapCallback,
                userInfo: userInfo
            ) else {
                startedFlag.withLock { $0 = false }
                readySemaphore.signal()
                return
            }

            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            let runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(runLoop, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)

            self.stateLock.withLockUnchecked { state in
                state.tapPort = tap
                state.runLoop = runLoop
            }

            startedFlag.withLock { $0 = true }
            readySemaphore.signal()

            CFRunLoopRun()

            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            self.stateLock.withLockUnchecked { state in
                state.tapPort = nil
                state.runLoop = nil
            }
        }

        thread.name = "touchbridge.event-tap"
        thread.qualityOfService = .userInteractive
        self.tapThread = thread
        thread.start()

        readySemaphore.wait()
        return startedFlag.withLock { $0 }
    }

    public func stop() {
        stateLock.withLockUnchecked { state in
            if let tap = state.tapPort {
                CGEvent.tapEnable(tap: tap, enable: false)
            }
            if let runLoop = state.runLoop {
                CFRunLoopStop(runLoop)
            }
        }
        tapThread = nil
    }

    private static let eventTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else {
            return Unmanaged.passUnretained(event)
        }
        let controller = Unmanaged<EventTapController>.fromOpaque(userInfo).takeUnretainedValue()
        return controller.handleEvent(type: type, event: event)
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            stateLock.withLockUnchecked { state in
                if let tapPort = state.tapPort {
                    CGEvent.tapEnable(tap: tapPort, enable: true)
                }
            }
            return Unmanaged.passUnretained(event)
        }

        if event.getIntegerValueField(.eventSourceUserData) == SyntheticEventTag.magic {
            return Unmanaged.passUnretained(event)
        }

        let snapshot = stateLock.withLockUnchecked {
            ($0.isRebelleActive, $0.shouldSuppressNativeEvents, $0.suppressEnabled)
        }
        let isRebelleActive = snapshot.0
        let shouldSuppress = snapshot.1
        let suppressEnabled = snapshot.2

        guard isRebelleActive else {
            return Unmanaged.passUnretained(event)
        }

        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
            onNonSyntheticMouseDown()
            return Unmanaged.passUnretained(event)
        }

        guard shouldSuppress && suppressEnabled else {
            return Unmanaged.passUnretained(event)
        }

        if type == .scrollWheel {
            onSuppressedEvent?("scrollWheel")
            return nil
        }

        if type.rawValue == Self.rawGestureEventType || type.rawValue == Self.rawFluidGestureEventType {
            onSuppressedEvent?("gesture(\(type.rawValue))")
            return nil
        }

        if type == .mouseMoved || type == .tabletPointer {
            onSuppressedEvent?(type == .tabletPointer ? "tabletPointer" : "mouseMoved")
            return nil
        }

        return Unmanaged.passUnretained(event)
    }
}
