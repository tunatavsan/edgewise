import Foundation

/// The built-in panel's brightness level against the luminance of white. macOS's level is already perceptual: measured
/// on a MacBook Pro 14 (2026-12-13), ln(nits) rises by the same 2.9 per unit of level from 0.6 to 1.0, so equal finger
/// travel is an equal step for the eye.
public enum BrightnessScale {
    public static let slope = 2.9

    /// The level at which white reaches `nits`, when white at level 1 is `top` nits.
    public static func level(forNits nits: Double, top: Double) -> Double {
        guard nits > 0, top > 0 else { return 0 }
        return 1 + log(nits / top) / slope
    }

    public static func nits(at level: Double, top: Double) -> Double {
        top * exp(slope * (level - 1))
    }
}

/// The boost range, from white at the top of the normal range (`base`) to the panel's peak, on the same perceptual
/// scale: each share of the travel multiplies the luminance by the same factor, so 800, 1000 and 1200 nits sit evenly
/// along it instead of crowding the bottom.
public enum BoostScale {
    public static let peak = 1600.0

    public static func nits(at fraction: Double, base: Double, peak: Double = peak) -> Double {
        guard base > 0, peak > base else { return base }
        return base * pow(peak / base, min(max(fraction, 0), 1))
    }

    /// The boost position of `nits`, or nil when it lies outside the range.
    public static func fraction(forNits nits: Double, base: Double, peak: Double = peak) -> Double? {
        guard base > 0, peak > base, nits > base, nits < peak else { return nil }
        return log(nits / base) / log(peak / base)
    }
}

/// Points a slow finger settles on: brightness detents in the normal range, nits detents in the boost. A slow finger
/// that reaches a point, or comes within `pullIn` of one ahead, lands on it; the level then holds there until the
/// finger has travelled `hold` past it and carries on from the point without a jump. A fast finger passes straight
/// through. Every value stays reachable: the hold only delays the level, it never skips a range.
public struct Magnet: Sendable, Equatable {
    /// Positions in level units, inside the slide's range.
    public var points: [Double]
    /// Finger travel, in trackpad heights, the level stays on a point (about 3 mm).
    public var hold: Double
    /// Level distance ahead of a slow finger at which a point pulls the level onto it.
    public var pullIn: Double
    /// Trackpad heights per second; a faster finger passes points without landing (about 80 mm/s).
    public var captureSpeed: Double
    /// Seconds of the finger's momentum projected on lift to pick a point just ahead to settle on.
    public var projection: Double

    public init(
        points: [Double], hold: Double = 0.04, pullIn: Double = 0.012, captureSpeed: Double = 1.04,
        projection: Double = 0.05
    ) {
        self.points = points.sorted()
        self.hold = hold
        self.pullIn = pullIn
        self.captureSpeed = captureSpeed
        self.projection = projection
    }

    /// The first point a move from `from` to `to` reaches or comes within `pullIn` of, inside `range`.
    public func point(from: Double, to: Double, inside range: ClosedRange<Double>) -> Double? {
        let epsilon = 1e-9
        if to > from {
            return points.first { $0 > from + epsilon && $0 <= to + pullIn && $0 > range.lowerBound && $0 < range.upperBound }
        }
        if to < from {
            return points.last { $0 < from - epsilon && $0 >= to - pullIn && $0 > range.lowerBound && $0 < range.upperBound }
        }
        return nil
    }
}

/// Where a quick, short brightness flick goes: straight to the next stop, nothing in between. In the normal range the
/// stops are the minimum, 200 and 400 nits and the top; past the top, when the boost may be used, 800 to 1400 nits in
/// steps of 200 and the panel's peak. A flick up at the top goes straight into the boost (the author's choice,
/// 2026-12-13: from 600, a flick goes to 800); only a slow slide meets the wall there.
public enum BrightnessFlick {
    public static let normalStops: [Double] = [200, 400]
    public static let boostStops: [Double] = [800, 1000, 1200, 1400]

    /// The next stop in nits from `start` nits towards `direction` (+1 brighter), or nil when there is none that way.
    /// `floor` and `top` are the normal range's ends in nits; `peak` is the boost's, nil when the boost is not to be used.
    public static func next(from start: Double, towards direction: Double, floor: Double, top: Double, peak: Double?)
        -> Double?
    {
        guard direction != 0, top > 0 else { return nil }
        // A start within 1 % of a stop counts as on it: readings and conversions land close, not exact.
        let margin = max(2, start * 0.01)
        var stops = [floor] + normalStops.filter { $0 > floor * 1.04 && $0 < top * 0.96 } + [top]
        // The boost's stops count only from the top or inside the boost: a flick from 583 nits stops at the top.
        if let peak, peak > top, start >= top - margin {
            stops += boostStops.filter { $0 > top * 1.04 && $0 < peak * 0.97 } + [peak]
        }
        return direction > 0 ? stops.first { $0 > start + margin } : stops.last { $0 < start - margin }
    }
}

/// How the HUD rounds nits: fifties from 100 nits up (the author's choice, 2026-12-13: fifties, not tens), tens
/// below, where a fifty would read 0 or 50 for the dimmest levels.
public enum NitsReadout {
    public static func step(at nits: Double) -> Double { nits < 95 ? 10 : 50 }

    public static func rounded(_ nits: Double) -> Double {
        let step = step(at: nits)
        return (nits / step).rounded() * step
    }

    /// The highest reading at or below `nits`.
    public static func roundedDown(_ nits: Double) -> Double {
        let step = step(at: nits)
        return (nits / step + 1e-9).rounded(.down) * step
    }
}

/// Whether a brightness stroke's moves reach the screen yet. A stroke whose first moves are fast may be a flick, which
/// jumps straight to its stop with nothing in between (the author, 2026-12-13: nothing in between may show); its moves are held
/// back until it lifts as a flick or outgrows one. Lengths are in pad heights, times in milliseconds.
public struct FlickHold: Sendable, Equatable {
    /// A flick is at most this long, lifting within `milliseconds` of its first move (about 12 mm, 220 ms) ...
    public static let travel = 0.16
    public static let milliseconds = 220.0
    /// ... or, when very quick, this long within `quickMilliseconds`: the author's quick flicks ran 16-20 mm in
    /// 80-96 ms, while deliberate full-range slides take 350 ms or more.
    public static let quickTravel = 0.27
    public static let quickMilliseconds = 120.0
    /// A move at least this fast (pad heights per second, 100 mm/s) this soon after the first (ms) starts the hold.
    /// The author's flicks run 150-250 mm/s, deliberate slides 10-60 mm/s.
    public static let speed = 100.0 / 76.8
    public static let decisionMilliseconds = 40.0

    public enum Step: Sendable, Equatable {
        /// Show this move.
        case show
        /// Keep this move off the screen: the stroke may still be a flick.
        case hold
        /// The stroke has outgrown a flick: show at once where it has got to, then go on as a slide.
        case release
    }

    public private(set) var holding = false
    /// The first move was slow, which may only be the rest before it: it is held, and the next move decides.
    private var probing = false
    private var decided = false

    public init() {}

    /// Shows the stroke from now on: it can no longer be a flick (its finger stopped past a flick's time).
    public mutating func release() {
        holding = false
        probing = false
        decided = true
    }

    /// The longest a flick may be `age` ms after its first move.
    public static func limit(at age: Double) -> Double { age <= quickMilliseconds ? quickTravel : travel }

    /// One move of `distance` pad heights over `seconds`, `age` ms after the stroke's first move, with `travel` pad
    /// heights covered since (signed or not). `enabled` is false when flicks are off.
    /// The first move's pace takes in any rest before it, so a slow first move is held one move more and the next
    /// move's own pace decides: a slow slide is shown one frame late, a rest-then-flick shows nothing in between.
    public mutating func move(distance: Double, seconds: Double, age: Double, travel: Double, enabled: Bool) -> Step {
        let fast = abs(distance) / max(seconds, 0.002) >= Self.speed
        if !decided {
            if !enabled {
                decided = true
            } else if !holding {
                holding = true
                probing = !fast
                decided = fast
            } else if probing {
                guard fast, age <= Self.decisionMilliseconds else {
                    release()
                    return .release
                }
                probing = false
                decided = true
            }
        }
        guard holding else { return .show }
        guard age <= Self.milliseconds, abs(travel) <= Self.limit(at: age) else {
            release()
            return .release
        }
        return .hold
    }
}
