import Foundation

/// The headphone limit: with a headset, a volume slide or key that starts below the limit stops at it.
public enum HeadphoneLimit {
    /// The limit as a level (0.7 for 70); nil when it does not apply (no headset, off, or 100).
    public static func cap(headphones: Bool, limitPercent: Int) -> Double? {
        guard headphones, limitPercent > 0, limitPercent < 100 else { return nil }
        return Double(limitPercent) / 100
    }

    /// A key press from `level` towards `next`: stops at `cap` when it would go past it from below. At the cap the
    /// next press goes on.
    public static func clamp(level: Double, next: Double, cap: Double?) -> Double {
        guard let cap, level < cap - 0.001, next > cap else { return next }
        return cap
    }

    /// The cap the HUD marks for a level: while at or below it.
    public static func shown(level: Double, cap: Double?) -> Double? {
        guard let cap, level <= cap + 0.001 else { return nil }
        return cap
    }
}

/// The keyboard's volume and brightness keys: one step of `KeySettings.stepPercent`, on a lattice.
public enum KeyStep {
    /// Option-Shift moves a fifth of a step.
    public static func size(percent: Int, fine: Bool) -> Double {
        Double(percent) / 100 / (fine ? 5 : 1)
    }

    /// The next multiple of `step` in the direction of the press, so levels always land on the lattice.
    public static func stepped(_ level: Double, by step: Double, up: Bool) -> Double {
        let index = level / step
        let next = up ? (index + 0.001).rounded(.down) + 1 : (index - 0.001).rounded(.up) - 1
        return min(max(next * step, 0), 1)
    }

    public struct Volume: Sendable, Equatable {
        public var level: Double
        public var muted: Bool
    }

    /// A volume up or down press. Like the system, the first press up after a mute only unmutes when there is a level
    /// to return to; a press down to zero mutes.
    public static func volume(level: Double, muted: Bool, up: Bool, step: Double, cap: Double?) -> Volume {
        guard up else {
            let next = stepped(level, by: step, up: false)
            return Volume(level: next, muted: next < 0.001)
        }
        if muted, level > 0.001 { return Volume(level: level, muted: false) }
        let next = HeadphoneLimit.clamp(level: level, next: stepped(level, by: step, up: true), cap: cap)
        return Volume(level: next, muted: false)
    }

    /// A brightness press in the normal range; never below `minimum` (the panel goes black below about 2 %).
    public static func brightness(level: Double, up: Bool, step: Double, minimum: Double) -> Double {
        max(stepped(level, by: step, up: up), min(minimum, level))
    }

    /// A second press up at the top within this long of the first goes through the wall into the boost (ms).
    public static let doublePressMilliseconds = 400.0

    public static func isDoublePress(last: Double?, now: Double) -> Bool {
        guard let last else { return false }
        return now - last < doublePressMilliseconds
    }
}
