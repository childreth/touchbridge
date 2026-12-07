import CoreGraphics
import Foundation
import TouchBridgeCore
import os

public enum SyntheticEventTag {
    /// Unique 64-bit tag attached to every synthesized CGEvent via `.eventSourceUserData`
    /// so our own CGEventTap immediately passes synthetic events through without feedback loops.
    public static let magic: Int64 = 0x5442_5247_5442_0001
}

public final class EventSynthesizer: @unchecked Sendable {
    private struct ActiveState {
        var activeMode: GestureMode?
        var activeKeyCode: CGKeyCode?
        var heldModifierCombo: KeyCombo?
        var isMouseDown: Bool = false
        var anchorPoint: CGPoint = .zero
        var currentDragPoint: CGPoint = .zero
        var activeDisplayBounds: CGRect = .zero
        var remainderX: Double = 0.0
        var remainderY: Double = 0.0
        var restoreCursorOnRelease: Bool = true
        var rotateStyle: RotateStyle = .horizontal
        var orbitCenter: CGPoint = .zero
        var orbitRadius: Double = 220.0
        var orbitAngleRadians: Double = -.pi / 2.0
    }

    private let lock = OSAllocatedUnfairLock(initialState: ActiveState())
    private let eventSource: CGEventSource?
    private let dryRun: Bool

    public init(dryRun: Bool) {
        self.dryRun = dryRun
        self.eventSource = CGEventSource(stateID: .privateState)
    }

    public func triggerKeyCombo(_ combo: KeyCombo) {
        guard !dryRun else { return }
        guard let code = KeyCodeMap.keyCode(for: combo.key) else { return }
        let flags = KeyCodeMap.eventFlags(for: combo.modifiers)

        lock.withLock { _ in
            postKeyEvent(keyCode: code, keyDown: true, flags: flags)
            postKeyEvent(keyCode: code, keyDown: false, flags: flags)
        }
    }

    public func triggerKeySequence(_ combos: [KeyCombo]) {
        guard !dryRun else { return }
        for combo in combos {
            triggerKeyCombo(combo)
        }
    }

    public func beginHoldModifier(_ combo: KeyCombo) {
        guard !dryRun else { return }
        lock.withLock { state in
            if state.heldModifierCombo != nil {
                releaseHeldModifierLocked(&state)
            }

            let flags = KeyCodeMap.eventFlags(for: combo.modifiers)
            if combo.key.isEmpty, let primaryMod = combo.modifiers.first {
                let modCode = KeyCodeMap.modifierKeyCode(for: primaryMod)
                postKeyEvent(keyCode: modCode, keyDown: true, flags: flags)
                state.heldModifierCombo = combo
            } else if let code = KeyCodeMap.keyCode(for: combo.key) {
                postKeyEvent(keyCode: code, keyDown: true, flags: flags)
                state.heldModifierCombo = combo
            }
        }
    }

    public func endHoldModifier() {
        guard !dryRun else { return }
        lock.withLock { state in
            releaseHeldModifierLocked(&state)
        }
    }

    public func beginGesture(
        mode: GestureMode,
        config: TouchBridgeConfig,
        targetPID: pid_t?
    ) {
        guard !dryRun else { return }

        lock.withLock { state in
            if state.activeMode != nil {
                releaseLocked(&state)
            }

            let anchor = currentCursorLocation()
            let bounds = displayBounds(containing: anchor)
            let keyCode = keyCode(for: mode)

            state.activeMode = mode
            state.activeKeyCode = keyCode
            state.anchorPoint = anchor
            state.activeDisplayBounds = bounds
            state.remainderX = 0.0
            state.remainderY = 0.0
            state.restoreCursorOnRelease = config.restoreCursorOnRelease
            state.rotateStyle = config.rotateStyle

            let startPoint: CGPoint
            if mode == .rotate && config.rotateStyle == .circular {
                let winBounds = frontmostWindowBounds(for: targetPID) ?? bounds
                let center = CGPoint(x: winBounds.midX, y: winBounds.midY)
                let maxRadius = Double(min(winBounds.width, winBounds.height)) * 0.35
                let radius = max(50.0, min(config.rotateOrbitRadius, maxRadius))
                let initialAngle = -.pi / 2.0

                state.orbitCenter = center
                state.orbitRadius = radius
                state.orbitAngleRadians = initialAngle
                startPoint = CGPoint(
                    x: center.x + cos(initialAngle) * radius,
                    y: center.y + sin(initialAngle) * radius
                )
            } else {
                startPoint = anchor
            }

            state.currentDragPoint = startPoint

            postKeyEvent(keyCode: keyCode, keyDown: true, flags: [])
            postMouseEvent(type: .leftMouseDown, at: startPoint, deltaX: 0, deltaY: 0)
            state.isMouseDown = true
        }
    }

    public func drag(mode: GestureMode, dx: Double, dy: Double, angleDegrees: Double) {
        guard !dryRun else { return }

        lock.withLock { state in
            guard state.activeMode == mode, state.isMouseDown else { return }

            if mode == .rotate && state.rotateStyle == .circular {
                let deltaRad = angleDegrees * .pi / 180.0
                state.orbitAngleRadians -= deltaRad

                let nextPoint = CGPoint(
                    x: state.orbitCenter.x + cos(state.orbitAngleRadians) * state.orbitRadius,
                    y: state.orbitCenter.y + sin(state.orbitAngleRadians) * state.orbitRadius
                )
                let appliedDX = Int64((nextPoint.x - state.currentDragPoint.x).rounded())
                let appliedDY = Int64((nextPoint.y - state.currentDragPoint.y).rounded())
                state.currentDragPoint = nextPoint

                postMouseEvent(
                    type: .leftMouseDragged,
                    at: nextPoint,
                    deltaX: appliedDX,
                    deltaY: appliedDY
                )
                return
            }

            state.remainderX += dx
            state.remainderY += dy

            let stepX = state.remainderX.rounded(.towardZero)
            let stepY = state.remainderY.rounded(.towardZero)
            if stepX == 0 && stepY == 0 {
                return
            }
            state.remainderX -= stepX
            state.remainderY -= stepY

            let safeRect = safeInteriorRect(for: state.activeDisplayBounds)
            var nextPoint = CGPoint(
                x: state.currentDragPoint.x + stepX,
                y: state.currentDragPoint.y + stepY
            )

            if !safeRect.isEmpty && !safeRect.contains(nextPoint) {
                let clampedEnd = clamp(point: nextPoint, to: safeRect)
                postMouseEvent(type: .leftMouseUp, at: clampedEnd, deltaX: 0, deltaY: 0)
                let recenter = clamp(point: state.anchorPoint, to: safeRect)
                CGWarpMouseCursorPosition(recenter)
                CGAssociateMouseAndMouseCursorPosition(1)
                postMouseEvent(type: .leftMouseDown, at: recenter, deltaX: 0, deltaY: 0)
                state.currentDragPoint = recenter
                nextPoint = clamp(
                    point: CGPoint(x: recenter.x + stepX, y: recenter.y + stepY),
                    to: safeRect
                )
            }

            let appliedDX = Int64((nextPoint.x - state.currentDragPoint.x).rounded())
            let appliedDY = Int64((nextPoint.y - state.currentDragPoint.y).rounded())
            state.currentDragPoint = nextPoint

            postMouseEvent(
                type: .leftMouseDragged,
                at: nextPoint,
                deltaX: appliedDX,
                deltaY: appliedDY
            )
        }
    }

    public func endGesture(mode: GestureMode) {
        guard !dryRun else { return }
        lock.withLock { state in
            guard state.activeMode == mode || state.isMouseDown || state.activeKeyCode != nil else {
                return
            }
            releaseLocked(&state)
        }
    }

    public func emergencyReleaseAll() {
        guard !dryRun else { return }
        lock.withLock { state in
            releaseLocked(&state)
            releaseHeldModifierLocked(&state)
        }
    }

    // MARK: - Private Helpers

    private func releaseHeldModifierLocked(_ state: inout ActiveState) {
        guard let combo = state.heldModifierCombo else { return }
        state.heldModifierCombo = nil

        if combo.key.isEmpty, let primaryMod = combo.modifiers.first {
            let modCode = KeyCodeMap.modifierKeyCode(for: primaryMod)
            postKeyEvent(keyCode: modCode, keyDown: false, flags: [])
        } else if let code = KeyCodeMap.keyCode(for: combo.key) {
            postKeyEvent(keyCode: code, keyDown: false, flags: [])
        }
    }

    private func releaseLocked(_ state: inout ActiveState) {
        if state.isMouseDown {
            postMouseEvent(type: .leftMouseUp, at: state.currentDragPoint, deltaX: 0, deltaY: 0)
            state.isMouseDown = false
        }

        if let keyCode = state.activeKeyCode {
            postKeyEvent(keyCode: keyCode, keyDown: false, flags: [])
            state.activeKeyCode = nil
        }

        if state.activeMode != nil && state.restoreCursorOnRelease {
            CGWarpMouseCursorPosition(state.anchorPoint)
            CGAssociateMouseAndMouseCursorPosition(1)
        }

        state.activeMode = nil
        state.remainderX = 0.0
        state.remainderY = 0.0
    }

    private func keyCode(for mode: GestureMode) -> CGKeyCode {
        switch mode {
        case .pan:
            return CGKeyCode(0x31) // Space
        case .zoom:
            return CGKeyCode(0x06) // ANSI Z
        case .rotate:
            return CGKeyCode(0x0F) // ANSI R
        }
    }

    private func currentCursorLocation() -> CGPoint {
        if let event = CGEvent(source: nil) {
            return event.location
        }
        return .zero
    }

    private func displayBounds(containing point: CGPoint) -> CGRect {
        var displayID: CGDirectDisplayID = 0
        var count: UInt32 = 0
        let err = CGGetDisplaysWithPoint(point, 1, &displayID, &count)
        if err == .success && count > 0 {
            return CGDisplayBounds(displayID)
        }
        return CGDisplayBounds(CGMainDisplayID())
    }

    private func frontmostWindowBounds(for pid: pid_t?) -> CGRect? {
        guard let pid else { return nil }
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }

        var bestRect: CGRect?
        var bestArea: CGFloat = 0

        for info in infoList {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? Int32,
                  ownerPID == pid else {
                continue
            }
            let layer = (info[kCGWindowLayer as String] as? Int) ?? 0
            guard layer == 0 else { continue }
            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict),
                  rect.width >= 200, rect.height >= 200 else {
                continue
            }
            let area = rect.width * rect.height
            if area > bestArea {
                bestArea = area
                bestRect = rect
            }
        }
        return bestRect
    }

    private func safeInteriorRect(for bounds: CGRect) -> CGRect {
        let inset: CGFloat = 16.0
        guard bounds.width > inset * 4, bounds.height > inset * 4 else {
            return bounds
        }
        return bounds.insetBy(dx: inset, dy: inset)
    }

    private func clamp(point: CGPoint, to rect: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(point.x, rect.minX), rect.maxX),
            y: min(max(point.y, rect.minY), rect.maxY)
        )
    }

    private func postKeyEvent(keyCode: CGKeyCode, keyDown: Bool, flags: CGEventFlags) {
        guard let event = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: keyDown) else {
            return
        }
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: SyntheticEventTag.magic)
        event.post(tap: .cghidEventTap)
    }

    private func postMouseEvent(type: CGEventType, at point: CGPoint, deltaX: Int64, deltaY: Int64) {
        guard let event = CGEvent(
            mouseEventSource: eventSource,
            mouseType: type,
            mouseCursorPosition: point,
            mouseButton: .left
        ) else {
            return
        }
        event.flags = []
        event.setIntegerValueField(.eventSourceUserData, value: SyntheticEventTag.magic)
        event.setIntegerValueField(.mouseEventDeltaX, value: deltaX)
        event.setIntegerValueField(.mouseEventDeltaY, value: deltaY)
        event.post(tap: .cghidEventTap)
    }
}
