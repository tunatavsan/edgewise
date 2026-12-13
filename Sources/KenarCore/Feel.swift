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
