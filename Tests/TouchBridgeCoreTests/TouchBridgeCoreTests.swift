import Foundation
import Testing
@testable import TouchBridgeCore

@Suite("TouchBridgeCore Tests")
struct TouchBridgeCoreTests {

    @Test("Decodes exact PRD Section 5 config.json with defaults for extended fields")
    func testPRDConfigDecoding() throws {
        let prdJSON = """
        {
          "rebelleBundlePrefix": "com.escapemotions.rebelle",
          "panDeadzone": 0.008,
          "zoomDeadzone": 0.015,
          "rotateDeadzoneDegrees": 5.0,
          "panSensitivity": 1400.0,
          "zoomSensitivity": 1200.0,
          "rotateSensitivity": 6.0,
          "invertZoom": false,
          "invertRotate": false,
          "lockSingleGesturePerTouch": true
        }
        """

        let config = try JSONDecoder().decode(TouchBridgeConfig.self, from: Data(prdJSON.utf8))
        #expect(config.rebelleBundlePrefix == "com.escapemotions.rebelle")
        #expect(config.panDeadzone == 0.008)
        #expect(config.zoomDeadzone == 0.015)
        #expect(config.rotateDeadzoneDegrees == 5.0)
        #expect(config.panSensitivity == 1400.0)
        #expect(config.zoomSensitivity == 1200.0)
        #expect(config.rotateSensitivity == 6.0)
        #expect(config.lockSingleGesturePerTouch == true)
        #expect(config.allowSimultaneousTransform == false)
        #expect(config.restoreCursorOnRelease == true)
    }

    @Test("Supports allowSimultaneousTransform alias in config.json")
    func testAllowSimultaneousTransformAlias() throws {
        let json = """
        {
          "allowSimultaneousTransform": true
        }
        """
        let config = try JSONDecoder().decode(TouchBridgeConfig.self, from: Data(json.utf8))
        #expect(config.lockSingleGesturePerTouch == false)
        #expect(config.allowSimultaneousTransform == true)
    }

    @Test("Matches Rebelle bundle identifiers case-insensitively")
    func testBundleIdentifierMatching() {
        let config = TouchBridgeConfig.default
        #expect(config.matchesBundleIdentifier("com.escapemotions.rebelle7"))
        #expect(config.matchesBundleIdentifier("com.escapemotions.rebelle8.pro"))
        #expect(config.matchesBundleIdentifier("COM.ESCAPEMOTIONS.REBELLE"))
        #expect(!config.matchesBundleIdentifier("com.apple.Terminal"))
        #expect(!config.matchesBundleIdentifier(nil))
    }

    @Test("Micro-jitter within deadzones stays undecided while suppressing native events")
    func testDeadzoneHoldsUndecided() {
        var sm = GestureStateMachine(config: .default)
        let f1 = [
            TouchPoint(id: 1, x: 0.40, y: 0.50),
            TouchPoint(id: 2, x: 0.60, y: 0.50)
        ]
        let a1 = sm.processFrame(touches: f1, isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.0)
        #expect(a1.isEmpty)
        #expect(sm.shouldSuppressNativeEvents == true)

        // Small jitter below panDeadzone (0.008) and zoomDeadzone (0.015)
        let f2 = [
            TouchPoint(id: 1, x: 0.402, y: 0.501),
            TouchPoint(id: 2, x: 0.602, y: 0.501)
        ]
        let a2 = sm.processFrame(touches: f2, isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.01)
        #expect(a2.isEmpty)
        #expect(sm.activeGestureMode == nil)
        #expect(sm.shouldSuppressNativeEvents == true)
    }

    @Test("Pan gesture maps trackpad Y-up to screen Y-down and ends cleanly on lift")
    func testPanGestureAndRelease() {
        var sm = GestureStateMachine(config: .default)
        let anchor = [
            TouchPoint(id: 1, x: 0.40, y: 0.40),
            TouchPoint(id: 2, x: 0.60, y: 0.40)
        ]
        _ = sm.processFrame(touches: anchor, isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.0)

        // Move both fingers right (+0.02) and up (+0.01 in trackpad coords)
        let moved = [
            TouchPoint(id: 1, x: 0.42, y: 0.41),
            TouchPoint(id: 2, x: 0.62, y: 0.41)
        ]
        let actions = sm.processFrame(touches: moved, isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.02)

        #expect(actions.count == 2)
        #expect(actions[0] == .beginGesture(mode: .pan))
        if case .drag(let mode, let dx, let dy, _, _) = actions[1] {
            #expect(mode == .pan)
            #expect(abs(dx - (0.02 * 1400.0)) < 0.001)
            // Trackpad +Y (up) maps to screen -Y (up)
            #expect(abs(dy - (-0.01 * 1400.0)) < 0.001)
        } else {
            Issue.record("Expected .drag action")
        }

        // Lift one finger (touchCount == 1) -> must release Pan
        let lifted = [TouchPoint(id: 1, x: 0.42, y: 0.41)]
        let releaseActions = sm.processFrame(touches: lifted, isRebelleActive: true, pressedMouseButtons: 1, timestampSeconds: 1.04)
        #expect(releaseActions == [.endGesture(mode: .pan, reason: "touch-count-1")])
        #expect(sm.activeGestureMode == nil)
        #expect(sm.shouldSuppressNativeEvents == false)
    }

    @Test("Zoom gesture spreads to positive dx and respects invertZoom")
    func testZoomGesture() {
        var cfg = TouchBridgeConfig.default
        cfg.invertZoom = true
        var sm = GestureStateMachine(config: cfg)

        let f1 = [
            TouchPoint(id: 10, x: 0.40, y: 0.50),
            TouchPoint(id: 20, x: 0.60, y: 0.50)
        ]
        _ = sm.processFrame(touches: f1, isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.0)

        // Spread symmetrically by +0.04 total distance (centroid stays stationary)
        let f2 = [
            TouchPoint(id: 10, x: 0.38, y: 0.50),
            TouchPoint(id: 20, x: 0.62, y: 0.50)
        ]
        let actions = sm.processFrame(touches: f2, isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.02)
        #expect(actions.count == 2)
        #expect(actions[0] == .beginGesture(mode: .zoom))
        if case .drag(let mode, let dx, let dy, _, _) = actions[1] {
            #expect(mode == .zoom)
            #expect(abs(dx - (-0.04 * 1200.0)) < 0.001)
            #expect(dy == 0.0)
        } else {
            Issue.record("Expected zoom drag action")
        }
    }

    @Test("Rotate gesture handles atan2 +/-180 degree seam wrap and shuffled finger order")
    func testRotateAcrossPiBoundaryAndShuffledOrder() {
        var sm = GestureStateMachine(config: .default)

        // Fingers nearly horizontal pointing left: angle ~ +177 deg
        let r = 0.20
        func pair(degrees: Double, reverseOrder: Bool = false) -> [TouchPoint] {
            let rad = degrees * .pi / 180.0
            let dx = cos(rad) * r
            let dy = sin(rad) * r
            let a = TouchPoint(id: 1, x: 0.5 - dx * 0.5, y: 0.5 - dy * 0.5)
            let b = TouchPoint(id: 2, x: 0.5 + dx * 0.5, y: 0.5 + dy * 0.5)
            return reverseOrder ? [b, a] : [a, b]
        }

        _ = sm.processFrame(touches: pair(degrees: 177.0), isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.0)
        // Cross +180 -> -175 (which is a +8 degree CCW twist) AND reverse array order
        let actions = sm.processFrame(
            touches: pair(degrees: -175.0, reverseOrder: true),
            isRebelleActive: true,
            pressedMouseButtons: 0,
            timestampSeconds: 1.02
        )

        #expect(actions.count == 2)
        #expect(actions[0] == .beginGesture(mode: .rotate))
        if case .drag(let mode, let dx, let dy, let angleDeg, _) = actions[1] {
            #expect(mode == .rotate)
            #expect(abs(dx - (8.0 * 6.0)) < 0.05)
            #expect(abs(angleDeg - 8.0) < 0.05)
            #expect(dy == 0.0)
        } else {
            Issue.record("Expected rotate drag action")
        }
    }

    @Test("Focus loss mid-gesture immediately releases held modifier and mouse")
    func testFocusLossReleasesGesture() {
        var sm = GestureStateMachine(config: .default)
        _ = sm.processFrame(
            touches: [TouchPoint(id: 1, x: 0.4, y: 0.5), TouchPoint(id: 2, x: 0.6, y: 0.5)],
            isRebelleActive: true,
            pressedMouseButtons: 0,
            timestampSeconds: 1.0
        )
        _ = sm.processFrame(
            touches: [TouchPoint(id: 1, x: 0.45, y: 0.5), TouchPoint(id: 2, x: 0.65, y: 0.5)],
            isRebelleActive: true,
            pressedMouseButtons: 0,
            timestampSeconds: 1.02
        )
        #expect(sm.activeGestureMode == .pan)

        let release = sm.setRebelleActive(false)
        #expect(release == [.endGesture(mode: .pan, reason: "focus-lost")])
        #expect(sm.activeGestureMode == nil)
        #expect(sm.shouldSuppressNativeEvents == false)
    }

    @Test("Pen conflict prior to touch prevents gesture start; mid-gesture press aborts cleanly")
    func testPenConflictSafety() {
        var sm = GestureStateMachine(config: .default)

        // Stylus already pressing (pressedMouseButtons == 1)
        let a1 = sm.processFrame(
            touches: [TouchPoint(id: 1, x: 0.4, y: 0.5), TouchPoint(id: 2, x: 0.6, y: 0.5)],
            isRebelleActive: true,
            pressedMouseButtons: 1,
            timestampSeconds: 1.0
        )
        let a2 = sm.processFrame(
            touches: [TouchPoint(id: 1, x: 0.48, y: 0.5), TouchPoint(id: 2, x: 0.68, y: 0.5)],
            isRebelleActive: true,
            pressedMouseButtons: 1,
            timestampSeconds: 1.02
        )
        #expect(a1.isEmpty)
        #expect(a2.isEmpty)
        #expect(sm.activeGestureMode == nil)
        #expect(sm.shouldSuppressNativeEvents == false)

        // Lift fingers -> back to idle
        _ = sm.processFrame(touches: [], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.05)

        // Start a normal pan with stylus lifted
        _ = sm.processFrame(
            touches: [TouchPoint(id: 3, x: 0.4, y: 0.5), TouchPoint(id: 4, x: 0.6, y: 0.5)],
            isRebelleActive: true,
            pressedMouseButtons: 0,
            timestampSeconds: 1.10
        )
        _ = sm.processFrame(
            touches: [TouchPoint(id: 3, x: 0.45, y: 0.5), TouchPoint(id: 4, x: 0.65, y: 0.5)],
            isRebelleActive: true,
            pressedMouseButtons: 0,
            timestampSeconds: 1.12
        )
        #expect(sm.activeGestureMode == .pan)

        // Stylus touches down mid-gesture -> notifyPenConflict() aborts immediately
        let abort = sm.notifyPenConflict()
        #expect(abort == [.endGesture(mode: .pan, reason: "pen-conflict")])
        #expect(sm.activeGestureMode == nil)
    }

    @Test("Unlocked mode switches cleanly from pan to zoom when competing motion exceeds threshold")
    func testUnlockedModeSwitching() {
        var cfg = TouchBridgeConfig.default
        cfg.lockSingleGesturePerTouch = false
        var sm = GestureStateMachine(config: cfg)

        _ = sm.processFrame(
            touches: [TouchPoint(id: 1, x: 0.40, y: 0.50), TouchPoint(id: 2, x: 0.60, y: 0.50)],
            isRebelleActive: true,
            pressedMouseButtons: 0,
            timestampSeconds: 1.0
        )
        let panStart = sm.processFrame(
            touches: [TouchPoint(id: 1, x: 0.43, y: 0.50), TouchPoint(id: 2, x: 0.63, y: 0.50)],
            isRebelleActive: true,
            pressedMouseButtons: 0,
            timestampSeconds: 1.02
        )
        #expect(panStart.first == .beginGesture(mode: .pan))

        // Now spread fingers significantly (zoomDelta = +0.06 > zoomDeadzone * 1.35)
        let switchActions = sm.processFrame(
            touches: [TouchPoint(id: 1, x: 0.40, y: 0.50), TouchPoint(id: 2, x: 0.66, y: 0.50)],
            isRebelleActive: true,
            pressedMouseButtons: 0,
            timestampSeconds: 1.04
        )
        #expect(switchActions.count == 3)
        #expect(switchActions[0] == .endGesture(mode: .pan, reason: "mode-switch-to-zoom"))
        #expect(switchActions[1] == .beginGesture(mode: .zoom))
        #expect(sm.activeGestureMode == .zoom)
    }

    @Test("Watchdog auto-releases active gesture if trackpad stops emitting frames")
    func testStaleFrameWatchdog() {
        var sm = GestureStateMachine(config: .default)
        _ = sm.processFrame(
            touches: [TouchPoint(id: 1, x: 0.4, y: 0.5), TouchPoint(id: 2, x: 0.6, y: 0.5)],
            isRebelleActive: true,
            pressedMouseButtons: 0,
            timestampSeconds: 10.0
        )
        _ = sm.processFrame(
            touches: [TouchPoint(id: 1, x: 0.45, y: 0.5), TouchPoint(id: 2, x: 0.65, y: 0.5)],
            isRebelleActive: true,
            pressedMouseButtons: 0,
            timestampSeconds: 10.02
        )
        #expect(sm.activeGestureMode == .pan)

        // Within timeout: still active
        #expect(sm.checkWatchdog(nowSeconds: 10.20).isEmpty)
        #expect(sm.activeGestureMode == .pan)

        // Past 350ms timeout: auto-released!
        let timeoutActions = sm.checkWatchdog(nowSeconds: 10.50)
        #expect(timeoutActions == [.endGesture(mode: .pan, reason: "stale-frame-timeout")])
        #expect(sm.activeGestureMode == nil)
    }

    @Test("Rotate gesture ignores impossible >45deg single-frame hardware spike")
    func testRotateSingleFrameSpikeGuard() {
        var sm = GestureStateMachine(config: .default)
        let r = 0.20
        func pair(degrees: Double) -> [TouchPoint] {
            let rad = degrees * .pi / 180.0
            let dx = cos(rad) * r
            let dy = sin(rad) * r
            return [
                TouchPoint(id: 1, x: 0.5 - dx * 0.5, y: 0.5 - dy * 0.5),
                TouchPoint(id: 2, x: 0.5 + dx * 0.5, y: 0.5 + dy * 0.5)
            ]
        }

        _ = sm.processFrame(touches: pair(degrees: 0.0), isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.0)
        let start = sm.processFrame(touches: pair(degrees: 10.0), isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.01)
        #expect(start.first == .beginGesture(mode: .rotate))

        // Inject an impossible 170-degree single-frame glitch
        let glitch = sm.processFrame(touches: pair(degrees: 180.0), isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.02)
        #expect(glitch.isEmpty)
    }

    @Test("2-finger tap toggles Eraser <-> Brush across staggered landing/lift frames")
    func testTwoFingerTapToggleAlternates() {
        var sm = GestureStateMachine(config: .default)

        // Tap 1: 0 -> 1 -> 2 -> 1 -> 0 within 100ms
        _ = sm.processFrame(touches: [TouchPoint(id: 1, x: 0.40, y: 0.50)], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.00)
        _ = sm.processFrame(touches: [TouchPoint(id: 1, x: 0.401, y: 0.500), TouchPoint(id: 2, x: 0.55, y: 0.50)], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.02)
        _ = sm.processFrame(touches: [TouchPoint(id: 2, x: 0.551, y: 0.501)], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.06)
        let tap1 = sm.processFrame(touches: [], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.08)

        #expect(tap1 == [.triggerTap(fingerCount: 2, combo: KeyCombo(key: "e"), label: "E (toggle)")])

        // Tap 2: should alternate to Brush ("b")
        _ = sm.processFrame(touches: [TouchPoint(id: 3, x: 0.40, y: 0.50), TouchPoint(id: 4, x: 0.55, y: 0.50)], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 2.00)
        let tap2 = sm.processFrame(touches: [], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 2.07)

        #expect(tap2 == [.triggerTap(fingerCount: 2, combo: KeyCombo(key: "b"), label: "B (toggle)")])
    }

    @Test("3-finger tap triggers Undo (Cmd+Z) and 4-finger tap triggers Redo (Shift+Cmd+Z)")
    func testThreeAndFourFingerTaps() {
        var sm = GestureStateMachine(config: .default)

        // 3-finger tap
        _ = sm.processFrame(
            touches: [
                TouchPoint(id: 1, x: 0.3, y: 0.5),
                TouchPoint(id: 2, x: 0.5, y: 0.5),
                TouchPoint(id: 3, x: 0.7, y: 0.5)
            ],
            isRebelleActive: true,
            pressedMouseButtons: 0,
            timestampSeconds: 1.0
        )
        let tap3 = sm.processFrame(touches: [], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.10)
        #expect(tap3 == [.triggerTap(fingerCount: 3, combo: KeyCombo(key: "z", modifiers: [.cmd]), label: "⌘Z")])

        // 4-finger tap
        _ = sm.processFrame(
            touches: [
                TouchPoint(id: 1, x: 0.2, y: 0.5),
                TouchPoint(id: 2, x: 0.4, y: 0.5),
                TouchPoint(id: 3, x: 0.6, y: 0.5),
                TouchPoint(id: 4, x: 0.8, y: 0.5)
            ],
            isRebelleActive: true,
            pressedMouseButtons: 0,
            timestampSeconds: 2.0
        )
        let tap4 = sm.processFrame(touches: [], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 2.12)
        #expect(tap4 == [.triggerTap(fingerCount: 4, combo: KeyCombo(key: "z", modifiers: [.cmd, .shift]), label: "⇧⌘Z")])
    }

    @Test("Tap is cancelled if fingers pan/drag or hold longer than tapMaxDurationMs")
    func testTapCancelledByPanOrLongHold() {
        var sm = GestureStateMachine(config: .default)

        // Short pan must NOT trigger a tap on lift
        _ = sm.processFrame(touches: [TouchPoint(id: 1, x: 0.40, y: 0.50), TouchPoint(id: 2, x: 0.60, y: 0.50)], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.00)
        _ = sm.processFrame(touches: [TouchPoint(id: 1, x: 0.44, y: 0.50), TouchPoint(id: 2, x: 0.64, y: 0.50)], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.03)
        let afterPan = sm.processFrame(touches: [], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.06)
        #expect(afterPan == [.endGesture(mode: .pan, reason: "touch-count-0")])

        // Stationary hold > 240ms must NOT trigger a tap
        _ = sm.processFrame(touches: [TouchPoint(id: 5, x: 0.40, y: 0.50), TouchPoint(id: 6, x: 0.60, y: 0.50)], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 2.00)
        let afterLongHold = sm.processFrame(touches: [], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 2.40)
        #expect(afterLongHold.isEmpty)
    }

    @Test("TapBinding JSON round-trip preserves shortcut and toggle modes")
    func testTapBindingsJSONRoundTrip() throws {
        var cfg = TouchBridgeConfig.default
        cfg.tapBindings.twoFingerTap = .toggle(
            first: KeyCombo(key: "e"),
            second: KeyCombo(key: "p")
        )
        cfg.tapBindings.threeFingerTap = .shortcut(KeyCombo(key: "0", modifiers: [.cmd, .alt]))
        cfg.tapBindings.fourFingerTap = .none

        let data = try cfg.prettyJSONData()
        let decoded = try JSONDecoder().decode(TouchBridgeConfig.self, from: data)
        #expect(decoded == cfg)
    }

    @Test("Left edge 1-finger vertical slide emits brush size steps and does not fire corner tap")
    func testLeftEdgeBrushSizeSlider() {
        var sm = GestureStateMachine(config: .default)

        // Touch down in left edge strip (x = 0.06 <= 0.12)
        _ = sm.processFrame(touches: [TouchPoint(id: 1, x: 0.06, y: 0.30)], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.00)
        // Move vertically past activationDeadzone (0.025)
        let activate = sm.processFrame(touches: [TouchPoint(id: 1, x: 0.06, y: 0.34)], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.02)
        #expect(activate.isEmpty)
        #expect(sm.shouldSuppressNativeEvents == true)

        // Move up by 0.07 (~2 steps of 0.032) -> two ']' keystrokes
        let upSteps = sm.processFrame(touches: [TouchPoint(id: 1, x: 0.06, y: 0.41)], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.04)
        #expect(upSteps.count == 2)
        #expect(upSteps[0] == .triggerStepKey(combo: KeyCombo(key: "]"), label: "Brush Size +"))

        // Move down by 0.04 (1 step) -> one '[' keystroke
        let downSteps = sm.processFrame(touches: [TouchPoint(id: 1, x: 0.06, y: 0.36)], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.06)
        #expect(downSteps == [.triggerStepKey(combo: KeyCombo(key: "["), label: "Brush Size −")])

        // Lift quickly -> must NOT fire a corner tap
        let lift = sm.processFrame(touches: [], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.08)
        #expect(lift.isEmpty)
        #expect(sm.shouldSuppressNativeEvents == false)
    }

    @Test("Fast inward 2-finger pinch triggers Quick-Pinch Snap; slow pinch does not")
    func testQuickPinchSnapToFit() {
        var sm = GestureStateMachine(config: .default)

        // Fast pinch: distance shrinks by 0.20 in 120ms
        _ = sm.processFrame(touches: [TouchPoint(id: 1, x: 0.25, y: 0.50), TouchPoint(id: 2, x: 0.75, y: 0.50)], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.00)
        _ = sm.processFrame(touches: [TouchPoint(id: 1, x: 0.35, y: 0.50), TouchPoint(id: 2, x: 0.65, y: 0.50)], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.08)
        let liftFast = sm.processFrame(touches: [], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.12)
        #expect(liftFast.contains(.triggerSequence(
            combos: [KeyCombo(key: "0", modifiers: [.cmd]), KeyCombo(key: "0", modifiers: [.cmd, .alt])],
            label: "Quick-Pinch Snap"
        )))

        // Slow pinch: takes 400ms (> 220ms) -> must NOT trigger snap
        _ = sm.processFrame(touches: [TouchPoint(id: 3, x: 0.25, y: 0.50), TouchPoint(id: 4, x: 0.75, y: 0.50)], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 2.00)
        _ = sm.processFrame(touches: [TouchPoint(id: 3, x: 0.35, y: 0.50), TouchPoint(id: 4, x: 0.65, y: 0.50)], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 2.35)
        let liftSlow = sm.processFrame(touches: [], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 2.40)
        #expect(liftSlow == [.endGesture(mode: .zoom, reason: "touch-count-0")])
    }

    @Test("4 trackpad corner tap zones fire shortcuts while center 1-finger tap does nothing")
    func testCornerTapZones() {
        var sm = GestureStateMachine(config: .default)

        // Top-Left corner (x=0.05, y=0.92) -> H (Flip Horizontal)
        _ = sm.processFrame(touches: [TouchPoint(id: 1, x: 0.05, y: 0.92)], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.00)
        let topLeft = sm.processFrame(touches: [], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.08)
        #expect(topLeft == [.triggerTap(fingerCount: 1, combo: KeyCombo(key: "h"), label: "Top-Left → H")])

        // Bottom-Right corner (x=0.92, y=0.06) -> Cmd+0 (Fit Screen)
        _ = sm.processFrame(touches: [TouchPoint(id: 2, x: 0.92, y: 0.06)], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 2.00)
        let bottomRight = sm.processFrame(touches: [], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 2.08)
        #expect(bottomRight == [.triggerTap(fingerCount: 1, combo: KeyCombo(key: "0", modifiers: [.cmd]), label: "Bottom-Right → ⌘0")])

        // Center tap (x=0.50, y=0.50) -> nothing
        _ = sm.processFrame(touches: [TouchPoint(id: 3, x: 0.50, y: 0.50)], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 3.00)
        let center = sm.processFrame(touches: [], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 3.08)
        #expect(center.isEmpty)
    }

    @Test("3-finger hold activates temporary Eyedropper, allows pen clicks, and releases cleanly without firing Undo tap")
    func testThreeFingerHoldModifier() {
        var sm = GestureStateMachine(config: .default)
        let threeFingers = [
            TouchPoint(id: 1, x: 0.35, y: 0.50),
            TouchPoint(id: 2, x: 0.50, y: 0.52),
            TouchPoint(id: 3, x: 0.65, y: 0.50)
        ]

        _ = sm.processFrame(touches: threeFingers, isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.00)
        // Watchdog at 1.28s (>= 260ms) activates hold even if fingers are stationary!
        let holdStart = sm.checkWatchdog(nowSeconds: 1.28)
        #expect(holdStart == [.beginHoldModifier(combo: KeyCombo(key: "", modifiers: [.alt]), label: "Eyedropper (Hold ⌥ Option)")])
        #expect(sm.isHoldingModifier == true)
        // Must NOT suppress stylus hover/clicks while holding Eyedropper!
        #expect(sm.shouldSuppressNativeEvents == false)

        // Stylus click while holding 3 fingers must NOT abort the hold
        let penClick = sm.notifyPenConflict()
        #expect(penClick.isEmpty)
        #expect(sm.isHoldingModifier == true)

        // Lift fingers -> ends hold cleanly and does NOT fire 3F Tap Undo
        let lift = sm.processFrame(touches: [], isRebelleActive: true, pressedMouseButtons: 0, timestampSeconds: 1.50)
        #expect(lift == [.endHoldModifier(reason: "touch-count-0")])
        #expect(sm.isHoldingModifier == false)
    }
}
