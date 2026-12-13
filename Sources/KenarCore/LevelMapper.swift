import Foundation

/// A haptic cue the mapper asks for while a level changes.
public enum Tick: Sendable, Equatable {
    /// The level reached its floor or 1.
    case limit
    /// The level crossed a detent (continuous mode) or moved one step (stepped mode).
    case detent
    /// A stepped level landed on a quarter (25, 50, 75 %).
    case mark
}

/// Velocity-dependent gain in three zones, from the author's measured slides (normal slide 145-220 mm/s at its peak,
/// fine adjustment about 23 mm/s): a crawl gets `preciseGain` for fine control, ordinary speeds move 1:1, and a flick
/// approaches `maxGain`. Speed is in trackpad heights per second. Each zone joins the next with a smoothstep, so the
/// gain has no kink a finger could feel.
public struct Acceleration: Sendable, Equatable {
    /// The gain starts rising above 1 here (about 60 mm/s) and reaches `maxGain` at `fastSpeed` (about 150 mm/s).
    public var slowSpeed: Double
    public var fastSpeed: Double
    public var maxGain: Double
    /// Time constant (seconds) of the speed estimate; keeps single-frame jitter from spiking the gain.
    public var smoothing: Double
    /// Gain at a crawl, for fine adjustment; 1 keeps a crawl linear.
    public var preciseGain: Double
    /// Below this speed (about 10 mm/s) the gain is `preciseGain`; it eases to 1 by `cruiseSpeed` (about 25 mm/s).
    public var preciseSpeed: Double
    public var cruiseSpeed: Double

    public init(
        slowSpeed: Double = 0.78, fastSpeed: Double = 1.95, maxGain: Double, smoothing: Double = 0.03,
        preciseGain: Double = 1, preciseSpeed: Double = 0.13, cruiseSpeed: Double = 0.33
    ) {
        self.slowSpeed = slowSpeed
        self.fastSpeed = fastSpeed
        self.maxGain = maxGain
        self.smoothing = smoothing
        self.preciseGain = preciseGain
        self.preciseSpeed = preciseSpeed
        self.cruiseSpeed = cruiseSpeed
    }

    /// Gain 1 everywhere: the old linear behaviour.
    public static let none = Acceleration(maxGain: 1)
    /// Volume is the costly one to get wrong (loud), so its flick gain is lower; its steps are coarse, so a crawl
    /// slows it less.
    public static let volume = Acceleration(maxGain: 2.5, preciseGain: 0.75)
    public static let brightness = Acceleration(maxGain: 3.0, preciseGain: 0.5)

    public var isLinear: Bool { maxGain <= 1 && preciseGain >= 1 }

    public func gain(at speed: Double) -> Double {
        func smoothstep(_ x: Double) -> Double {
            let t = min(max(x, 0), 1)
            return t * t * (3 - 2 * t)
        }
        if preciseGain < 1, speed < cruiseSpeed {
            let t = smoothstep((speed - preciseSpeed) / max(cruiseSpeed - preciseSpeed, 1e-9))
            return preciseGain + (1 - preciseGain) * t
        }
        guard maxGain > 1 else { return 1 }
        return 1 + (maxGain - 1) * smoothstep((speed - slowSpeed) / max(fastSpeed - slowSpeed, 1e-9))
    }
}

/// Applies vertical movement to a level in floor...ceiling. A slide over `usableHeight` of the trackpad covers the
/// whole range at sensitivity 1 and gain 1.
///
/// Two modes:
/// - continuous (`step == 0`): the level follows the finger. With a `magnet` it settles on the magnet's points (see
///   `Magnet`) and ticks only there; without one, detents only drive haptic ticks.
/// - stepped (`step > 0`, floor must be 0): the level is a multiple of `step`. A virtual `position` follows the
///   finger and a Schmitt trigger turns it into a step index: the index moves up at `(n + 0.5 + hysteresis) * step`
///   and down at `(n - 0.5 - hysteresis) * step`, so a finger resting on a boundary never flickers. The level stays
///   at its starting value until the finger has travelled `firstMove * step`, then lands on the next step in the
///   direction of travel and anchors `position` there.
///
/// `ceiling` below 1 is a wall (the headphone limit): the level stops there with a limit tick.
///
/// Ticks never repeat while a finger trembles on a boundary: an end ticks again only after the level moved away from
/// it, and a detent ticks again only after the level moved half a detent away from it.
public struct LevelMapper: Sendable {
    public var sensitivity: Double
    public var inverted: Bool
    public var detentPercent: Int
    public var floor: Double
    public let ceiling: Double
    public var magnet: Magnet?
    /// Share of the trackpad height that maps to the full range.
    public var usableHeight: Double = 0.85
    public var limitRearm: Double = 0.02
    /// Stepped mode: size of one step as a share of the range (0.05 = 5 %). 0 means continuous.
    public var step: Double
    public var acceleration: Acceleration
    /// Stepped mode: half-width of the dead band around a step boundary, in steps.
    public var hysteresis: Double = 0.15
    /// Stepped mode: travel, in steps, before the first change.
    public var firstMove: Double = 0.35

    public private(set) var level: Double
    /// The level the slide started from, unclamped, for undoing it.
    public let startLevel: Double
    /// The virtual finger position in level units (after gain and sensitivity).
    public private(set) var position: Double
    /// Smoothed finger speed in trackpad heights per second.
    public private(set) var speed: Double = 0
    /// The magnet point the level is holding on, if any.
    public private(set) var heldPoint: Double?
    private var escape = 0.0
    /// Sign of the finger's last move along the level (+1 up the range).
    private var direction = 0.0
    private var limitArmed: Bool
    private var lastDetent: Double?
    private var index: Int?

    /// `floor` never pushes a level that is already below it upwards: it becomes the starting level instead. A
    /// `ceiling` the level already sits on or above does not apply.
    public init(
        start: Double, sensitivity: Double, inverted: Bool, detentPercent: Int, floor: Double = 0,
        step: Double = 0, acceleration: Acceleration = .none, ceiling: Double = 1, magnet: Magnet? = nil
    ) {
        let start = min(max(start, 0), 1)
        let floor = min(max(floor, 0), start)
        let ceiling = start < ceiling - 0.0005 ? min(max(ceiling, 0), 1) : 1
        self.level = start
        self.position = start
        self.startLevel = start
        self.sensitivity = sensitivity
        self.inverted = inverted
        self.detentPercent = detentPercent
        self.floor = floor
        self.ceiling = ceiling
        self.magnet = magnet
        self.step = step
        self.acceleration = acceleration
        self.limitArmed = start > floor + 0.0005 && start < ceiling - 0.0005
        self.lastDetent = nil
        self.index = nil
    }

    /// Moves by `delta` (share of trackpad height, positive upwards) over `dt` seconds since the previous call and
    /// returns the tick crossed, if any.
    public mutating func apply(_ delta: Double, dt: Double = 1.0 / 125) -> Tick? {
        let signed = inverted ? -delta : delta
        let move = signed * trackGain(abs(delta), dt: dt) * sensitivity / usableHeight
        if signed != 0 { direction = signed > 0 ? 1 : -1 }
        return step > 0 ? applyStepped(move) : applyContinuous(move, finger: signed)
    }

    /// On lift: the magnet point the finger's momentum carries the level to, if one lies just ahead. A fast flick,
    /// a resting finger or a level already holding on a point settles where it is.
    public func landing() -> Double? {
        guard step == 0, let magnet, heldPoint == nil, direction != 0, speed > 0.02, speed < magnet.captureSpeed
        else { return nil }
        let reach = speed * acceleration.gain(at: speed) * sensitivity / usableHeight * magnet.projection
        let ahead = Magnet(points: magnet.points, pullIn: 0)
        return ahead.point(from: level, to: level + direction * reach, inside: floor...ceiling)
    }

    /// On lift after a short, quick flick: the next stop from `base` towards `direction` (+1 up the range), where the
    /// stops are the magnet's points and the two ends of the range. Nil when the finger was not moving fast at the
    /// lift, when there are no magnet points, or when no stop lies that way.
    public func flickStop(from base: Double, towards direction: Double) -> Double? {
        guard step == 0, let magnet, direction != 0, speed >= magnet.captureSpeed else { return nil }
        let stops = [floor] + magnet.points.filter { $0 > floor && $0 < ceiling } + [ceiling]
        let margin = 0.004
        return direction > 0 ? stops.first { $0 > base + margin } : stops.last { $0 < base - margin }
    }

    private mutating func trackGain(_ distance: Double, dt: Double) -> Double {
        let dt = min(max(dt, 0.002), 0.05)
        let alpha = 1 - exp(-dt / max(acceleration.smoothing, 1e-6))
        speed += alpha * (distance / dt - speed)
        return acceleration.isLinear ? 1 : acceleration.gain(at: speed)
    }

    private mutating func applyContinuous(_ move: Double, finger: Double) -> Tick? {
        let previous = level
        if let point = heldPoint, let magnet {
            escape += finger
            guard abs(escape) > magnet.hold else { return nil }
            // Let go: carry on from the point with the finger travel beyond the hold, at this move's gain.
            let past = escape - (escape > 0 ? magnet.hold : -magnet.hold)
            heldPoint = nil
            escape = 0
            let carried = finger != 0 ? move * past / finger : 0
            let next = min(max(point + carried, floor), ceiling)
            level = next
            position = next
            return next != previous ? limitTick(next) : nil
        }

        let next = min(max(level + move, floor), ceiling)
        if let magnet, move != 0, speed < magnet.captureSpeed,
            let point = magnet.point(from: previous, to: next, inside: floor...ceiling)
        {
            // Land on the point; travel already past it counts towards letting go (negative while short of it).
            heldPoint = point
            escape = (next - point) * finger / move
            level = point
            position = point
            return .mark
        }
        level = next
        position = next
        guard next != previous else { return nil }
        if let tick = limitTick(next) { return tick }

        guard magnet == nil, detentPercent > 0 else { return nil }
        let step = Double(detentPercent) / 100
        if let last = lastDetent, abs(next - last) >= step / 2 { lastDetent = nil }
        let epsilon = 1e-9
        let line: Double? =
            next > previous
            ? ((next / step + epsilon).rounded(.down) > (previous / step + epsilon).rounded(.down)
                ? (next / step + epsilon).rounded(.down) * step : nil)
            : ((next / step - epsilon).rounded(.up) < (previous / step - epsilon).rounded(.up)
                ? (next / step - epsilon).rounded(.up) * step : nil)
        guard let line else { return nil }
        if let last = lastDetent, abs(last - line) < epsilon { return nil }
        lastDetent = line
        return .detent
    }

    /// The limit tick for a level that just moved to `next`, once per arrival at an end.
    private mutating func limitTick(_ next: Double) -> Tick? {
        if next - floor >= limitRearm, ceiling - next >= limitRearm { limitArmed = true }
        guard next == floor || next == ceiling else { return nil }
        guard limitArmed else { return nil }
        limitArmed = false
        return .limit
    }

    private mutating func applyStepped(_ move: Double) -> Tick? {
        let epsilon = 1e-9
        let steps = Int((1 / step).rounded())
        let top = min(Int((ceiling / step + epsilon).rounded(.down)), steps)
        let previous = level
        position = min(max(position + move, 0), Double(top) * step)

        var n: Int
        if let current = index {
            n = current
        } else {
            // Hold the starting level until the finger has really gone somewhere.
            let travel = position - startLevel
            guard abs(travel) >= firstMove * step else { return nil }
            n =
                travel > 0
                ? Int((startLevel / step + epsilon).rounded(.down)) + 1
                : Int((startLevel / step - epsilon).rounded(.up)) - 1
            n = min(max(n, 0), top)
            position = Double(n) * step
        }
        while n < top, position >= (Double(n) + 0.5 + hysteresis) * step { n += 1 }
        while n > 0, position <= (Double(n) - 0.5 - hysteresis) * step { n -= 1 }
        index = n
        level = min(Double(n) * step, 1)
        guard abs(level - previous) > epsilon else { return nil }

        if n == 0 || n == top {
            guard limitArmed else { return nil }
            limitArmed = false
            return .limit
        }
        limitArmed = true
        let perQuarter = max(steps / 4, 1)
        return steps % 4 == 0 && n % perQuarter == 0 ? .mark : .detent
    }
}

/// Moves an output value towards a moving target on a fixed-rate timer, so jittery finger input still produces a
/// gliding output. Two modes: a critically damped spring (no overshoot, eases in and out; for brightness) and a short
/// linear ramp (a de-zipper for stepped changes; for volume). `advance` is exact for any `dt`.
public struct LevelSmoother: Sendable {
    public enum Mode: Sendable, Equatable {
        /// Critically damped spring with natural frequency `omega` (rad/s). 95 % settled after ~4.74 / omega.
        case spring(omega: Double)
        /// Linear ramp that restarts from the current value at every new target.
        case ramp(duration: Double)
    }

    public var mode: Mode
    public var range: ClosedRange<Double>
    public private(set) var value: Double
    public private(set) var velocity: Double = 0
    public private(set) var target: Double
    private var rampFrom: Double
    private var rampElapsed: Double = 0

    public init(value: Double, mode: Mode, range: ClosedRange<Double> = 0...1) {
        let value = min(max(value, range.lowerBound), range.upperBound)
        self.mode = mode
        self.range = range
        self.value = value
        self.target = value
        self.rampFrom = value
    }

    /// True once the value sits on the target and no velocity is left; the timer can stop.
    public var isSettled: Bool { value == target && velocity == 0 }

    public mutating func retarget(_ newTarget: Double) {
        let clamped = min(max(newTarget, range.lowerBound), range.upperBound)
        guard clamped != target else { return }
        target = clamped
        rampFrom = value
        rampElapsed = 0
    }

    /// Jumps without gliding: for undoing a slide.
    public mutating func snap(to newValue: Double) {
        let clamped = min(max(newValue, range.lowerBound), range.upperBound)
        value = clamped
        target = clamped
        rampFrom = clamped
        velocity = 0
        rampElapsed = 0
    }

    @discardableResult
    public mutating func advance(by dt: Double) -> Double {
        guard dt > 0, !isSettled else { return value }
        switch mode {
        case .spring(let omega):
            let c1 = value - target
            let c2 = velocity + omega * c1
            let decay = exp(-omega * dt)
            value = target + (c1 + c2 * dt) * decay
            velocity = (c2 - omega * (c1 + c2 * dt)) * decay
            if value < range.lowerBound || value > range.upperBound {
                value = min(max(value, range.lowerBound), range.upperBound)
                velocity = 0
            }
            if abs(value - target) < 0.0005, abs(velocity) < 0.01 {
                value = target
                velocity = 0
            }
        case .ramp(let duration):
            rampElapsed += dt
            let fraction = duration > 0 ? min(rampElapsed / duration, 1) : 1
            let next = fraction >= 1 ? target : rampFrom + (target - rampFrom) * fraction
            velocity = fraction >= 1 ? 0 : (next - value) / dt
            value = next
        }
        return value
    }
}
