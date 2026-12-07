import Foundation

public struct TouchPoint: Sendable, Equatable {
    public let id: Int32
    public let x: Double
    public let y: Double
    public let isTouching: Bool

    public init(id: Int32, x: Double, y: Double, isTouching: Bool = true) {
        self.id = id
        self.x = x
        self.y = y
        self.isTouching = isTouching
    }
}

public enum GestureMode: String, Sendable, Equatable {
    case pan = "PAN"
    case zoom = "ZOOM"
    case rotate = "ROTATE"
}

public enum BridgeAction: Sendable, Equatable {
    case beginGesture(mode: GestureMode)
    case drag(mode: GestureMode, dx: Double, dy: Double, angleDegrees: Double = 0.0, debugSummary: String)
    case endGesture(mode: GestureMode, reason: String)
    case triggerTap(fingerCount: Int, combo: KeyCombo, label: String)
    case triggerSequence(combos: [KeyCombo], label: String)
    case triggerStepKey(combo: KeyCombo, label: String)
    case beginHoldModifier(combo: KeyCombo, label: String)
    case endHoldModifier(reason: String)
}

public struct TwoFingerMetrics: Sendable, Equatable {
    public let centroidX: Double
    public let centroidY: Double
    public let distance: Double
    public let angleRadians: Double

    public init(p1: TouchPoint, p2: TouchPoint) {
        self.centroidX = (p1.x + p2.x) * 0.5
        self.centroidY = (p1.y + p2.y) * 0.5
        let dx = p2.x - p1.x
        let dy = p2.y - p1.y
        self.distance = hypot(dx, dy)
        self.angleRadians = atan2(dy, dx)
    }
}

public enum GestureMath {
    /// Normalizes an angular delta in radians to the range (-pi, pi].
    public static func normalizeAngleDelta(_ delta: Double) -> Double {
        var wrapped = delta.truncatingRemainder(dividingBy: 2.0 * .pi)
        if wrapped > .pi {
            wrapped -= 2.0 * .pi
        } else if wrapped <= -.pi {
            wrapped += 2.0 * .pi
        }
        return wrapped
    }

    public static func radiansToDegrees(_ radians: Double) -> Double {
        radians * 180.0 / .pi
    }
}
