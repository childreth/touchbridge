import Foundation

public struct GestureStateMachine: Sendable {
    public enum Phase: Sendable, Equatable {
        case idle
        case suppressedForPenConflict
        case trackingUndecided(AnchorState)
        case locked(LockedState)
    }

    public struct AnchorState: Sendable, Equatable {
        public let fingerAId: Int32
        public let fingerBId: Int32
        public let startTimestamp: Double
        public let initialMetrics: TwoFingerMetrics
        public var previousMetrics: TwoFingerMetrics
        public var unwrappedAngleDeltaRadians: Double
        public var lastTimestamp: Double
    }

    public struct LockedState: Sendable, Equatable {
        public let fingerAId: Int32
        public let fingerBId: Int32
        public let startTimestamp: Double
        public var mode: GestureMode
        public var previousMetrics: TwoFingerMetrics
        public var cumulativePanX: Double
        public var cumulativePanY: Double
        public var cumulativeDistanceDelta: Double
        public var cumulativeAngleRadians: Double
        public var competingPanX: Double
        public var competingPanY: Double
        public var competingDistanceDelta: Double
        public var competingAngleRadians: Double
        public var lastTimestamp: Double
    }

    private struct TapCandidate: Sendable {
        let startTime: Double
        var peakFingerCount: Int
        var initialPositions: [Int32: (x: Double, y: Double)]
        var firstTouchPosition: (x: Double, y: Double)?
        var invalidated: Bool
    }

    private enum EdgeSide: Sendable, Equatable {
        case left
        case right
    }

    private struct EdgeSlideState: Sendable {
        let side: EdgeSide
        let fingerId: Int32
        let startX: Double
        let startY: Double
        var lastStepY: Double
        var activated: Bool
        var lastTimestamp: Double
    }

    private struct ThreeFingerHoldState: Sendable {
        let startTime: Double
        var lastFrameTime: Double
        var initialPositions: [Int32: (x: Double, y: Double)]
        var isActive: Bool
        var invalidated: Bool
    }

    public private(set) var config: TouchBridgeConfig
    public private(set) var phase: Phase = .idle
    public private(set) var activeTouchCount: Int = 0
    public private(set) var isRebelleActive: Bool = false

    private var tapCandidate: TapCandidate?
    private var edgeSlide: EdgeSlideState?
    private var threeFingerHold: ThreeFingerHoldState?
    private var toggleStateByFingerCount: [Int: Bool] = [:]
    private var toggleStateByCorner: [TrackpadCorner: Bool] = [:]

    public var activeGestureMode: GestureMode? {
        if case .locked(let state) = phase {
            return state.mode
        }
        return nil
    }

    public var isHoldingModifier: Bool {
        threeFingerHold?.isActive == true
    }

    /// True whenever Rebelle is frontmost and a 2-finger gesture or 1-finger edge slider
    /// is actively suppressing native trackpad/hover events.
    /// Deliberately FALSE while holding a 3-finger temporary modifier (e.g., Eyedropper/Shift)
    /// so the user can draw/pick with the stylus simultaneously!
    public var shouldSuppressNativeEvents: Bool {
        guard isRebelleActive else { return false }
        if edgeSlide?.activated == true {
            return true
        }
        switch phase {
        case .trackingUndecided, .locked:
            return true
        case .idle, .suppressedForPenConflict:
            return false
        }
    }

    public init(config: TouchBridgeConfig = .default) {
        self.config = config.validated()
    }

    public mutating func updateConfig(_ newConfig: TouchBridgeConfig) {
        self.config = newConfig.validated()
    }

    public mutating func setRebelleActive(_ active: Bool) -> [BridgeAction] {
        isRebelleActive = active
        if !active {
            tapCandidate = nil
            edgeSlide = nil
            var actions = releaseActiveGesture(reason: "focus-lost", nextPhase: .idle)
            actions.append(contentsOf: releaseThreeFingerHold(reason: "focus-lost"))
            return actions
        }
        return []
    }

    /// Invoked when a real (non-synthetic) mouse or stylus button press occurs while Rebelle is active.
    /// Note: Does NOT cancel an active 3-finger hold modifier so the artist can tap/draw while holding Eyedropper/Shift!
    public mutating func notifyPenConflict() -> [BridgeAction] {
        tapCandidate?.invalidated = true
        edgeSlide = nil
        switch phase {
        case .locked:
            return releaseActiveGesture(reason: "pen-conflict", nextPhase: .suppressedForPenConflict)
        case .trackingUndecided:
            phase = .suppressedForPenConflict
            return []
        case .idle, .suppressedForPenConflict:
            return []
        }
    }

    /// Watchdog tick (called every ~50–100ms):
    /// 1) Auto-releases held keys/mouse if trackpad frames stop arriving mid-gesture.
    /// 2) Activates 3-finger hold modifier even when 3 fingers rest completely motionless.
    public mutating func checkWatchdog(nowSeconds: Double) -> [BridgeAction] {
        let timeoutSeconds = Double(config.staleFrameTimeoutMs) / 1000.0
        var actions: [BridgeAction] = []

        switch phase {
        case .locked(let state):
            if nowSeconds - state.lastTimestamp > timeoutSeconds {
                activeTouchCount = 0
                tapCandidate = nil
                actions.append(contentsOf: releaseActiveGesture(reason: "stale-frame-timeout", nextPhase: .idle))
            }
        case .trackingUndecided(let anchor):
            if nowSeconds - anchor.lastTimestamp > timeoutSeconds {
                activeTouchCount = 0
                tapCandidate = nil
                phase = .idle
            }
        case .idle, .suppressedForPenConflict:
            if let candidate = tapCandidate, nowSeconds - candidate.startTime > max(timeoutSeconds, Double(config.tapMaxDurationMs) / 1000.0 + 0.1) {
                tapCandidate = nil
            }
        }

        if let slide = edgeSlide, nowSeconds - slide.lastTimestamp > timeoutSeconds {
            edgeSlide = nil
        }

        if var hold = threeFingerHold {
            if !hold.isActive && !hold.invalidated && isRebelleActive && activeTouchCount == 3 {
                let delaySec = Double(config.holdModifier.activationDelayMs) / 1000.0
                if nowSeconds - hold.startTime >= delaySec,
                   let combo = config.holdModifier.threeFingerHold.keyCombo {
                    hold.isActive = true
                    threeFingerHold = hold
                    tapCandidate?.invalidated = true
                    actions.append(.beginHoldModifier(combo: combo, label: config.holdModifier.threeFingerHold.displayTitle))
                }
            } else if hold.isActive && nowSeconds - hold.lastFrameTime > max(timeoutSeconds, 2.0) {
                // Only timeout an active 3-finger hold after >2s with zero frames (Bluetooth disconnect),
                // since stationary fingers can pause frame emission briefly on some trackpads.
                activeTouchCount = 0
                actions.append(contentsOf: releaseThreeFingerHold(reason: "stale-frame-timeout"))
            }
        }

        return actions
    }

    public mutating func processFrame(
        touches: [TouchPoint],
        isRebelleActive: Bool,
        pressedMouseButtons: UInt32,
        timestampSeconds: Double
    ) -> [BridgeAction] {
        self.isRebelleActive = isRebelleActive
        let activeTouches = touches.filter(\.isTouching)
        self.activeTouchCount = activeTouches.count

        guard isRebelleActive else {
            tapCandidate = nil
            edgeSlide = nil
            var actions = releaseActiveGesture(reason: "rebelle-inactive", nextPhase: .idle)
            actions.append(contentsOf: releaseThreeFingerHold(reason: "rebelle-inactive"))
            return actions
        }

        var actions: [BridgeAction] = []

        // 1. Update 3-finger hold modifier (runs alongside stylus clicks cleanly).
        actions.append(contentsOf: updateThreeFingerHold(activeTouches: activeTouches, timestamp: timestampSeconds))

        // 2. Update 1-finger trackpad edge sliders (Brush Size / Opacity).
        if activeTouches.count == 1 && !isHoldingModifier {
            actions.append(contentsOf: updateEdgeSlider(touch: activeTouches[0], pressedMouseButtons: pressedMouseButtons, timestamp: timestampSeconds))
        } else {
            edgeSlide = nil
        }

        // 3. Track 1F (corner) & 2F/3F/4F tap candidate across full 0 -> peak -> 0 contact lifecycle.
        var tapActions: [BridgeAction] = []
        updateTapCandidate(
            activeTouches: activeTouches,
            pressedMouseButtons: pressedMouseButtons,
            timestamp: timestampSeconds,
            outActions: &tapActions
        )

        // 4. Handle non-2-finger transitions (including Quick-Pinch Snap-to-Fit check on Zoom lift!).
        guard activeTouches.count == 2 else {
            let quickPinchAction = evaluateQuickPinchIfExitingZoom(
                nextTouchCount: activeTouches.count,
                timestamp: timestampSeconds
            )
            actions.append(contentsOf: releaseActiveGesture(
                reason: "touch-count-\(activeTouches.count)",
                nextPhase: .idle
            ))
            if let quickPinchAction {
                actions.append(quickPinchAction)
            }
            actions.append(contentsOf: tapActions)
            return actions
        }

        // 5. Core 2-finger Pan / Zoom / Rotate tracking.
        let sorted = activeTouches.sorted { $0.id < $1.id }
        let t0 = sorted[0]
        let t1 = sorted[1]

        switch phase {
        case .idle:
            if pressedMouseButtons != 0 {
                tapCandidate?.invalidated = true
                phase = .suppressedForPenConflict
                return actions
            }
            let metrics = TwoFingerMetrics(p1: t0, p2: t1)
            phase = .trackingUndecided(
                AnchorState(
                    fingerAId: t0.id,
                    fingerBId: t1.id,
                    startTimestamp: timestampSeconds,
                    initialMetrics: metrics,
                    previousMetrics: metrics,
                    unwrappedAngleDeltaRadians: 0.0,
                    lastTimestamp: timestampSeconds
                )
            )
            return actions

        case .suppressedForPenConflict:
            tapCandidate?.invalidated = true
            return actions

        case .trackingUndecided(var anchor):
            guard let (pA, pB) = matchFingers(activeTouches, idA: anchor.fingerAId, idB: anchor.fingerBId) else {
                let metrics = TwoFingerMetrics(p1: t0, p2: t1)
                phase = .trackingUndecided(
                    AnchorState(
                        fingerAId: t0.id,
                        fingerBId: t1.id,
                        startTimestamp: timestampSeconds,
                        initialMetrics: metrics,
                        previousMetrics: metrics,
                        unwrappedAngleDeltaRadians: 0.0,
                        lastTimestamp: timestampSeconds
                    )
                )
                return actions
            }

            if pressedMouseButtons != 0 {
                tapCandidate?.invalidated = true
                phase = .suppressedForPenConflict
                return actions
            }

            let current = TwoFingerMetrics(p1: pA, p2: pB)
            let stepAngle = GestureMath.normalizeAngleDelta(current.angleRadians - anchor.previousMetrics.angleRadians)
            anchor.unwrappedAngleDeltaRadians += stepAngle
            anchor.previousMetrics = current
            anchor.lastTimestamp = timestampSeconds

            let totalPanX = current.centroidX - anchor.initialMetrics.centroidX
            let totalPanY = current.centroidY - anchor.initialMetrics.centroidY
            let totalPanMag = hypot(totalPanX, totalPanY)
            let totalDistDelta = current.distance - anchor.initialMetrics.distance
            let totalAngleDeg = GestureMath.radiansToDegrees(anchor.unwrappedAngleDeltaRadians)

            guard let chosenMode = classifyMode(
                panMag: totalPanMag,
                distDelta: totalDistDelta,
                angleDegrees: totalAngleDeg,
                deadzoneScale: 1.0
            ) else {
                phase = .trackingUndecided(anchor)
                return actions
            }

            tapCandidate?.invalidated = true

            let locked = LockedState(
                fingerAId: anchor.fingerAId,
                fingerBId: anchor.fingerBId,
                startTimestamp: anchor.startTimestamp,
                mode: chosenMode,
                previousMetrics: current,
                cumulativePanX: totalPanX,
                cumulativePanY: totalPanY,
                cumulativeDistanceDelta: totalDistDelta,
                cumulativeAngleRadians: anchor.unwrappedAngleDeltaRadians,
                competingPanX: 0,
                competingPanY: 0,
                competingDistanceDelta: 0,
                competingAngleRadians: 0,
                lastTimestamp: timestampSeconds
            )
            phase = .locked(locked)

            actions.append(.beginGesture(mode: chosenMode))
            if let dragAction = makeDragAction(
                mode: chosenMode,
                stepPanX: totalPanX,
                stepPanY: totalPanY,
                stepDist: totalDistDelta,
                stepAngleRad: anchor.unwrappedAngleDeltaRadians,
                cumulativePanX: totalPanX,
                cumulativePanY: totalPanY,
                cumulativeDist: totalDistDelta,
                cumulativeAngleRad: anchor.unwrappedAngleDeltaRadians
            ) {
                actions.append(dragAction)
            }
            return actions

        case .locked(var state):
            tapCandidate?.invalidated = true

            guard let (pA, pB) = matchFingers(activeTouches, idA: state.fingerAId, idB: state.fingerBId) else {
                actions.append(contentsOf: releaseActiveGesture(reason: "finger-id-change", nextPhase: .idle))
                let metrics = TwoFingerMetrics(p1: t0, p2: t1)
                phase = .trackingUndecided(
                    AnchorState(
                        fingerAId: t0.id,
                        fingerBId: t1.id,
                        startTimestamp: timestampSeconds,
                        initialMetrics: metrics,
                        previousMetrics: metrics,
                        unwrappedAngleDeltaRadians: 0.0,
                        lastTimestamp: timestampSeconds
                    )
                )
                return actions
            }

            let current = TwoFingerMetrics(p1: pA, p2: pB)
            let rawStepAngle = GestureMath.normalizeAngleDelta(current.angleRadians - state.previousMetrics.angleRadians)
            let stepAngle = abs(GestureMath.radiansToDegrees(rawStepAngle)) > 45.0 ? 0.0 : rawStepAngle
            let stepPanX = current.centroidX - state.previousMetrics.centroidX
            let stepPanY = current.centroidY - state.previousMetrics.centroidY
            let stepDist = current.distance - state.previousMetrics.distance

            state.previousMetrics = current
            state.lastTimestamp = timestampSeconds
            state.cumulativePanX += stepPanX
            state.cumulativePanY += stepPanY
            state.cumulativeDistanceDelta += stepDist
            state.cumulativeAngleRadians += stepAngle

            if !config.lockSingleGesturePerTouch {
                state.competingPanX += stepPanX
                state.competingPanY += stepPanY
                state.competingDistanceDelta += stepDist
                state.competingAngleRadians += stepAngle

                let competingPanMag = hypot(state.competingPanX, state.competingPanY)
                let competingAngleDeg = GestureMath.radiansToDegrees(state.competingAngleRadians)

                if let candidate = classifyMode(
                    panMag: competingPanMag,
                    distDelta: state.competingDistanceDelta,
                    angleDegrees: competingAngleDeg,
                    deadzoneScale: config.modeSwitchDeadzoneScale
                ), candidate != state.mode {
                    let oldMode = state.mode
                    actions.append(.endGesture(mode: oldMode, reason: "mode-switch-to-\(candidate.rawValue.lowercased())"))
                    state.mode = candidate
                    state.competingPanX = 0
                    state.competingPanY = 0
                    state.competingDistanceDelta = 0
                    state.competingAngleRadians = 0
                    actions.append(.beginGesture(mode: candidate))
                } else {
                    switch state.mode {
                    case .pan:
                        if hypot(stepPanX, stepPanY) > 0.0005 {
                            state.competingDistanceDelta *= 0.85
                            state.competingAngleRadians *= 0.85
                        }
                    case .zoom:
                        if abs(stepDist) > 0.0005 {
                            state.competingPanX *= 0.85
                            state.competingPanY *= 0.85
                            state.competingAngleRadians *= 0.85
                        }
                    case .rotate:
                        if abs(stepAngle) > 0.005 {
                            state.competingPanX *= 0.85
                            state.competingPanY *= 0.85
                            state.competingDistanceDelta *= 0.85
                        }
                    }
                }
            }

            phase = .locked(state)

            if let dragAction = makeDragAction(
                mode: state.mode,
                stepPanX: stepPanX,
                stepPanY: stepPanY,
                stepDist: stepDist,
                stepAngleRad: stepAngle,
                cumulativePanX: state.cumulativePanX,
                cumulativePanY: state.cumulativePanY,
                cumulativeDist: state.cumulativeDistanceDelta,
                cumulativeAngleRad: state.cumulativeAngleRadians
            ) {
                actions.append(dragAction)
            }

            return actions
        }
    }

    // MARK: - Edge Sliders (1-Finger Vertical Scrub)

    private mutating func updateEdgeSlider(
        touch: TouchPoint,
        pressedMouseButtons: UInt32,
        timestamp: Double
    ) -> [BridgeAction] {
        guard case .idle = phase, pressedMouseButtons == 0 else {
            edgeSlide = nil
            return []
        }

        let cfg = config.edgeSliders

        if var slide = edgeSlide {
            guard slide.fingerId == touch.id else {
                edgeSlide = nil
                return []
            }
            slide.lastTimestamp = timestamp

            let sideCfg = slide.side == .left ? cfg.left : cfg.right
            guard sideCfg.enabled else {
                edgeSlide = nil
                return []
            }

            if !slide.activated {
                let dy = abs(touch.y - slide.startY)
                let dx = abs(touch.x - slide.startX)
                if dx > cfg.edgeZoneWidth {
                    // User dragged horizontally out of the edge strip (normal pointer move).
                    edgeSlide = nil
                    return []
                }
                if dy >= cfg.activationDeadzone && dy >= dx * 1.15 {
                    slide.activated = true
                    slide.lastStepY = touch.y
                    tapCandidate?.invalidated = true
                }
                edgeSlide = slide
                return []
            }

            // Emit discrete steps for each `stepDistance` vertical movement (trackpad +Y = up).
            var actions: [BridgeAction] = []
            while touch.y - slide.lastStepY >= cfg.stepDistance {
                slide.lastStepY += cfg.stepDistance
                actions.append(.triggerStepKey(combo: sideCfg.upCombo, label: "\(sideCfg.label) +"))
            }
            while slide.lastStepY - touch.y >= cfg.stepDistance {
                slide.lastStepY -= cfg.stepDistance
                actions.append(.triggerStepKey(combo: sideCfg.downCombo, label: "\(sideCfg.label) −"))
            }
            edgeSlide = slide
            return actions
        }

        // Check if initial 1-finger touchdown is inside an enabled left or right edge strip.
        let side: EdgeSide?
        if cfg.left.enabled && touch.x <= cfg.edgeZoneWidth {
            side = .left
        } else if cfg.right.enabled && touch.x >= (1.0 - cfg.edgeZoneWidth) {
            side = .right
        } else {
            side = nil
        }

        if let side {
            edgeSlide = EdgeSlideState(
                side: side,
                fingerId: touch.id,
                startX: touch.x,
                startY: touch.y,
                lastStepY: touch.y,
                activated: false,
                lastTimestamp: timestamp
            )
        }
        return []
    }

    // MARK: - Quick-Pinch Snap-to-Fit

    private func evaluateQuickPinchIfExitingZoom(
        nextTouchCount: Int,
        timestamp: Double
    ) -> BridgeAction? {
        guard config.quickPinch.action != .disabled,
              nextTouchCount < 2,
              case .locked(let state) = phase,
              state.mode == .zoom else {
            return nil
        }

        let elapsed = timestamp - state.startTimestamp
        let maxDurationSec = Double(config.quickPinch.maxDurationMs) / 1000.0
        guard elapsed <= maxDurationSec,
              state.cumulativeDistanceDelta <= -config.quickPinch.minPinchDelta else {
            return nil
        }

        let combos = config.quickPinch.action.keyCombos
        guard !combos.isEmpty else { return nil }
        return .triggerSequence(combos: combos, label: "Quick-Pinch Snap")
    }

    // MARK: - 3-Finger Hold Temporary Modifier

    private mutating func updateThreeFingerHold(
        activeTouches: [TouchPoint],
        timestamp: Double
    ) -> [BridgeAction] {
        guard config.holdModifier.threeFingerHold != .disabled else {
            return releaseThreeFingerHold(reason: "disabled")
        }

        guard activeTouches.count == 3 else {
            return releaseThreeFingerHold(reason: "touch-count-\(activeTouches.count)")
        }

        if threeFingerHold == nil {
            var positions: [Int32: (x: Double, y: Double)] = [:]
            for t in activeTouches {
                positions[t.id] = (t.x, t.y)
            }
            threeFingerHold = ThreeFingerHoldState(
                startTime: timestamp,
                lastFrameTime: timestamp,
                initialPositions: positions,
                isActive: false,
                invalidated: false
            )
            return []
        }

        guard var hold = threeFingerHold else { return [] }
        hold.lastFrameTime = timestamp

        if !hold.isActive && !hold.invalidated {
            let maxMove = config.tapMaxMovement * 1.8
            for t in activeTouches {
                if let start = hold.initialPositions[t.id] {
                    if hypot(t.x - start.x, t.y - start.y) > maxMove {
                        hold.invalidated = true
                        break
                    }
                } else {
                    hold.initialPositions[t.id] = (t.x, t.y)
                }
            }

            let delaySec = Double(config.holdModifier.activationDelayMs) / 1000.0
            if !hold.invalidated,
               timestamp - hold.startTime >= delaySec,
               let combo = config.holdModifier.threeFingerHold.keyCombo {
                hold.isActive = true
                threeFingerHold = hold
                tapCandidate?.invalidated = true
                return [.beginHoldModifier(combo: combo, label: config.holdModifier.threeFingerHold.displayTitle)]
            }
        }

        threeFingerHold = hold
        return []
    }

    private mutating func releaseThreeFingerHold(reason: String) -> [BridgeAction] {
        defer { threeFingerHold = nil }
        if threeFingerHold?.isActive == true {
            return [.endHoldModifier(reason: reason)]
        }
        return []
    }

    // MARK: - Multi-Finger & Corner Tap Recognition

    private mutating func updateTapCandidate(
        activeTouches: [TouchPoint],
        pressedMouseButtons: UInt32,
        timestamp: Double,
        outActions: inout [BridgeAction]
    ) {
        let maxDurationSec = Double(config.tapMaxDurationMs) / 1000.0

        if activeTouches.isEmpty {
            guard let candidate = tapCandidate else { return }
            tapCandidate = nil

            let elapsed = timestamp - candidate.startTime
            guard !candidate.invalidated, elapsed <= maxDurationSec else {
                return
            }

            // 1-Finger Corner Tap Zone check
            if candidate.peakFingerCount == 1,
               config.cornerTaps.enabled,
               let pos = candidate.firstTouchPosition,
               let corner = cornerForPosition(x: pos.x, y: pos.y) {
                let binding = config.cornerTaps.binding(for: corner)
                switch binding {
                case .none:
                    break
                case .shortcut(let combo):
                    outActions.append(
                        .triggerTap(
                            fingerCount: 1,
                            combo: combo,
                            label: "\(corner.rawValue) → \(combo.displayString)"
                        )
                    )
                case .toggle(let first, let second):
                    let useSecond = toggleStateByCorner[corner] ?? false
                    toggleStateByCorner[corner] = !useSecond
                    let chosen = useSecond ? second : first
                    outActions.append(
                        .triggerTap(
                            fingerCount: 1,
                            combo: chosen,
                            label: "\(corner.rawValue) → \(chosen.displayString) (toggle)"
                        )
                    )
                }
                return
            }

            // 2F / 3F / 4F Tap check
            guard (2...4).contains(candidate.peakFingerCount) else { return }

            let binding = config.tapBindings.binding(forFingerCount: candidate.peakFingerCount)
            switch binding {
            case .none:
                break
            case .shortcut(let combo):
                outActions.append(
                    .triggerTap(
                        fingerCount: candidate.peakFingerCount,
                        combo: combo,
                        label: combo.displayString
                    )
                )
            case .toggle(let first, let second):
                let useSecond = toggleStateByFingerCount[candidate.peakFingerCount] ?? false
                toggleStateByFingerCount[candidate.peakFingerCount] = !useSecond
                let chosen = useSecond ? second : first
                outActions.append(
                    .triggerTap(
                        fingerCount: candidate.peakFingerCount,
                        combo: chosen,
                        label: "\(chosen.displayString) (toggle)"
                    )
                )
            }
            return
        }

        if tapCandidate == nil {
            let blockedByState: Bool
            switch phase {
            case .locked, .suppressedForPenConflict:
                blockedByState = true
            case .idle, .trackingUndecided:
                blockedByState = pressedMouseButtons != 0 || isHoldingModifier
            }

            var positions: [Int32: (x: Double, y: Double)] = [:]
            for t in activeTouches {
                positions[t.id] = (t.x, t.y)
            }
            let firstPos = activeTouches.count == 1 ? (activeTouches[0].x, activeTouches[0].y) : nil
            tapCandidate = TapCandidate(
                startTime: timestamp,
                peakFingerCount: activeTouches.count,
                initialPositions: positions,
                firstTouchPosition: firstPos,
                invalidated: blockedByState || activeTouches.count > 4
            )
            return
        }

        guard var candidate = tapCandidate else { return }
        if !candidate.invalidated {
            if pressedMouseButtons != 0 || isHoldingModifier || edgeSlide?.activated == true {
                candidate.invalidated = true
            } else if timestamp - candidate.startTime > maxDurationSec {
                candidate.invalidated = true
            } else {
                candidate.peakFingerCount = max(candidate.peakFingerCount, activeTouches.count)
                if candidate.peakFingerCount > 4 {
                    candidate.invalidated = true
                } else {
                    for t in activeTouches {
                        if let startPos = candidate.initialPositions[t.id] {
                            let dist = hypot(t.x - startPos.x, t.y - startPos.y)
                            if dist > config.tapMaxMovement {
                                candidate.invalidated = true
                                break
                            }
                        } else {
                            candidate.initialPositions[t.id] = (t.x, t.y)
                        }
                    }
                }
            }
        }
        tapCandidate = candidate
    }

    private func cornerForPosition(x: Double, y: Double) -> TrackpadCorner? {
        let z = config.cornerTaps.cornerZoneSize
        // Trackpad Y increases bottom-to-top (y=1 is top edge, y=0 is bottom edge)
        if x <= z && y >= (1.0 - z) { return .topLeft }
        if x >= (1.0 - z) && y >= (1.0 - z) { return .topRight }
        if x <= z && y <= z { return .bottomLeft }
        if x >= (1.0 - z) && y <= z { return .bottomRight }
        return nil
    }

    // MARK: - Private Helpers

    private mutating func releaseActiveGesture(reason: String, nextPhase: Phase) -> [BridgeAction] {
        defer { phase = nextPhase }
        if case .locked(let state) = phase {
            return [.endGesture(mode: state.mode, reason: reason)]
        }
        return []
    }

    private func matchFingers(
        _ touches: [TouchPoint],
        idA: Int32,
        idB: Int32
    ) -> (TouchPoint, TouchPoint)? {
        guard let a = touches.first(where: { $0.id == idA }),
              let b = touches.first(where: { $0.id == idB }) else {
            return nil
        }
        return (a, b)
    }

    private func classifyMode(
        panMag: Double,
        distDelta: Double,
        angleDegrees: Double,
        deadzoneScale: Double
    ) -> GestureMode? {
        let panRatio = panMag / (config.panDeadzone * deadzoneScale)
        let zoomRatio = abs(distDelta) / (config.zoomDeadzone * deadzoneScale)
        let rotateRatio = abs(angleDegrees) / (config.rotateDeadzoneDegrees * deadzoneScale)

        var bestMode: GestureMode?
        var bestRatio = 1.0

        if panRatio > bestRatio {
            bestRatio = panRatio
            bestMode = .pan
        }
        if zoomRatio > bestRatio {
            bestRatio = zoomRatio
            bestMode = .zoom
        }
        if rotateRatio > bestRatio {
            bestRatio = rotateRatio
            bestMode = .rotate
        }
        return bestMode
    }

    private func makeDragAction(
        mode: GestureMode,
        stepPanX: Double,
        stepPanY: Double,
        stepDist: Double,
        stepAngleRad: Double,
        cumulativePanX: Double,
        cumulativePanY: Double,
        cumulativeDist: Double,
        cumulativeAngleRad: Double
    ) -> BridgeAction? {
        let dx: Double
        let dy: Double
        var angleDeltaDeg = 0.0
        let summary: String

        switch mode {
        case .pan:
            let signX = config.invertPanX ? -1.0 : 1.0
            let signY = config.invertPanY ? 1.0 : -1.0
            dx = stepPanX * config.panSensitivity * signX
            dy = stepPanY * config.panSensitivity * signY
            summary = String(
                format: "[MODE: PAN] dC=(%+.3f, %+.3f) -> drag=(%+.1fpx, %+.1fpx)",
                cumulativePanX, cumulativePanY, dx, dy
            )

        case .zoom:
            let sign = config.invertZoom ? -1.0 : 1.0
            dx = stepDist * config.zoomSensitivity * sign
            dy = 0.0
            summary = String(
                format: "[MODE: ZOOM] dDist=%+.4f -> dx=%+.1fpx",
                cumulativeDist, dx
            )

        case .rotate:
            let sign = config.invertRotate ? -1.0 : 1.0
            let stepDeg = GestureMath.radiansToDegrees(stepAngleRad)
            let cumDeg = GestureMath.radiansToDegrees(cumulativeAngleRad)
            angleDeltaDeg = stepDeg * config.rotateCircularGain * sign
            dx = stepDeg * config.rotateSensitivity * sign
            dy = 0.0
            if config.rotateStyle == .circular {
                summary = String(
                    format: "[MODE: ROTATE/CIRC] dTheta=%+.1fdeg -> step=%+.2fdeg",
                    cumDeg, angleDeltaDeg
                )
            } else {
                summary = String(
                    format: "[MODE: ROTATE/HORIZ] dTheta=%+.1fdeg -> dx=%+.1fpx",
                    cumDeg, dx
                )
            }
        }

        if mode == .rotate && config.rotateStyle == .circular {
            if abs(angleDeltaDeg) < 0.02 {
                return nil
            }
        } else if abs(dx) < 0.01 && abs(dy) < 0.01 {
            return nil
        }

        return .drag(mode: mode, dx: dx, dy: dy, angleDegrees: angleDeltaDeg, debugSummary: summary)
    }
}
