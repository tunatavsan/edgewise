import Foundation

/// A damped spring by its feel: `response` is the period of the undamped oscillation in seconds (how quick it is),
/// `dampingRatio` 1 settles without overshoot, below 1 overshoots and rings, above 1 creeps in.
struct Spring: Equatable, Sendable {
    var response: Double
    var dampingRatio: Double

    /// Moves a spring `dt` seconds on from `displacement` (value minus target) and `velocity`. Solved in closed
    /// form, so the result is exact for any frame length: a 60 Hz and a 120 Hz display draw the same curve.
    func step(displacement y: Double, velocity v: Double, dt: Double) -> (displacement: Double, velocity: Double) {
        guard dt > 0 else { return (y, v) }
        let w = 2 * Double.pi / max(response, 0.001)
        let z = max(dampingRatio, 0)
        if abs(z - 1) < 1e-6 {
            let b = v + w * y
            let e = exp(-w * dt)
            return ((y + b * dt) * e, (v - w * b * dt) * e)
        }
        if z < 1 {
            let wd = w * (1 - z * z).squareRoot()
            let b = (v + z * w * y) / wd
            let e = exp(-z * w * dt)
            let c = cos(wd * dt)
            let s = sin(wd * dt)
            let position = y * c + b * s
            return (e * position, e * (-z * w * position + wd * (b * c - y * s)))
        }
        let root = (z * z - 1).squareRoot()
        let r1 = -w * (z - root)
        let r2 = -w * (z + root)
        let c2 = (v - r1 * y) / (r2 - r1)
        let c1 = y - c2
        let e1 = exp(r1 * dt)
        let e2 = exp(r2 * dt)
        return (c1 * e1 + c2 * e2, c1 * r1 * e1 + c2 * r2 * e2)
    }
}

/// One animated number. Aiming it somewhere new keeps its value and its velocity, so a value that arrives mid-flight
/// bends the motion instead of restarting it. It keeps its own clock: `advance(to:)` moves it to a moment, and an aim
/// can wait for a later moment (a cover that follows the glass by 50 ms).
struct SpringValue {
    private(set) var value: Double
    private(set) var velocity = 0.0
    private(set) var target: Double
    private(set) var spring = HUDSprings.settle
    private(set) var clock = 0.0
    /// Below this distance from the target, and a matching speed, the value is at rest on its target.
    let precision: Double
    private var queued: (time: Double, target: Double, spring: Spring)?

    init(_ value: Double = 0, precision: Double = 0.0005) {
        self.value = value
        target = value
        self.precision = precision
    }

    /// At rest on its target with nothing waiting: what is drawn from it stops changing.
    var isSettled: Bool { queued == nil && velocity == 0 && value == target }

    /// The target it is heading for, or the one it will head for once a waiting aim starts.
    var destination: Double { queued?.target ?? target }

    mutating func advance(to time: Double) {
        if let aim = queued, aim.time <= time {
            move(to: aim.time)
            queued = nil
            target = aim.target
            spring = aim.spring
        }
        move(to: time)
    }

    private mutating func move(to time: Double) {
        let dt = time - clock
        guard dt > 0 else { return }
        clock = time
        guard !(velocity == 0 && value == target) else { return }
        let next = spring.step(displacement: value - target, velocity: velocity, dt: dt)
        if abs(next.displacement) < precision, abs(next.velocity) < precision * 30 {
            value = target
            velocity = 0
        } else {
            value = target + next.displacement
            velocity = next.velocity
        }
    }

    /// Heads for `target` from `time` on. A waiting aim is dropped.
    mutating func aim(_ target: Double, _ spring: Spring, at time: Double) {
        advance(to: time)
        queued = nil
        self.target = target
        self.spring = spring
    }

    /// Heads for `target` once `delay` has passed after `time`; until then it goes on as it was.
    mutating func aim(_ target: Double, _ spring: Spring, at time: Double, after delay: Double) {
        guard delay > 0 else { return aim(target, spring, at: time) }
        advance(to: time)
        queued = (time + delay, target, spring)
    }

    /// There at once, at rest.
    mutating func set(_ value: Double, at time: Double) {
        advance(to: time)
        queued = nil
        self.value = value
        target = value
        velocity = 0
    }

    /// Stops where it is, at rest: a way in still under way ends there.
    mutating func freeze(at time: Double) {
        set(value, at: time)
    }

    /// A push: the value keeps its target and is thrown off it at `speed` units a second, then springs back.
    mutating func kick(_ speed: Double, _ spring: Spring, at time: Double) {
        advance(to: time)
        queued = nil
        self.spring = spring
        velocity += speed
    }

    /// Follows `value` exactly, keeping the speed it moved at, so a spring that takes over later starts from it.
    mutating func track(_ value: Double, at time: Double) {
        let dt = time - clock
        velocity = dt > 0.0001 ? (value - self.value) / dt : velocity
        if dt > 0 { clock = time }
        queued = nil
        self.value = value
        target = value
        if abs(velocity) < precision * 30 { velocity = 0 }
    }
}

/// 0 at `from`, 1 at `to`, straight between.
func ramp(_ value: Double, _ from: Double, _ to: Double) -> Double {
    guard to != from else { return value >= to ? 1 : 0 }
    return min(max((value - from) / (to - from), 0), 1)
}

func clamp01(_ value: Double) -> Double { min(max(value, 0), 1) }

/// Smooth at both ends.
func smoothstep(_ value: Double) -> Double {
    let t = clamp01(value)
    return t * t * (3 - 2 * t)
}
