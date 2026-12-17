import CoreGraphics
import Foundation

/// A window gliding from where it is to where it goes, planned without any window: the frames to set and when.
public enum WindowGlide {
    /// How long a glide takes, seconds: the window arrives in about half of it, passes its place a little and settles
    /// back in the rest, so it lands instead of stopping dead.
    public static let duration = 0.5
    /// Steps per second. Every step is two Accessibility calls answered by the window's app, which then redraws at the
    /// new size; 60 a second is what apps keep up with, a 120 Hz display's rate is not.
    public static let rate = 60.0
    /// A step taking longer than this (milliseconds) means the app cannot keep up: the glide stops and the window jumps
    /// to its target.
    public static let slowStepMilliseconds = 40.0
    /// How far the spring would carry the window past its place, as a share of the travel: enough to feel it land, too
    /// little to see it bounce. The ending takes a little off it (the glide peaks at about 1.7 %).
    static let overshoot = 0.02
    /// When the spring is furthest past the target, as a share of the glide: late enough that the approach is
    /// unhurried, early enough that the settling back is over well before the end.
    static let peakShare = 0.6

    /// The spring's damping ratio, from its overshoot: a spring released at rest passes its target by
    /// e^(-ζπ / √(1 - ζ²)), so ζ = L / √(π² + L²) with L = -ln(overshoot). About 0.78.
    static let dampingRatio: Double = {
        let l = -log(overshoot)
        return l / (Double.pi * Double.pi + l * l).squareRoot()
    }()

    /// The underdamped spring released at rest from 0 towards 1, with time in glides (0 at the start, 1 at the end):
    /// its value and its velocity (per glide). Its damped frequency puts the first peak at `peakShare`.
    static func spring(_ s: Double) -> (value: Double, velocity: Double) {
        let zeta = dampingRatio
        let damped = Double.pi / peakShare
        let natural = damped / (1 - zeta * zeta).squareRoot()
        let decay = exp(-zeta * natural * s)
        let value = 1 - decay * (cos(damped * s) + zeta * natural / damped * sin(damped * s))
        let velocity = natural * natural / damped * decay * sin(damped * s)
        return (value, velocity)
    }

    /// Progress at `t` seconds of a glide lasting `duration`: 0 at the start, about 1.017 at its peak (60 % of the
    /// way), exactly 1 at the end. The spring is within 0.1 % of the target at the end but still moving a little; two
    /// cubics that vanish at the start, with no slope there, take up exactly that, so the glide ends on the target at
    /// rest and still starts from rest.
    public static func progress(at t: Double, duration: Double = duration) -> Double {
        guard duration > 0 else { return 1 }
        let s = min(max(t / duration, 0), 1)
        let end = spring(1)
        // h1 rises from 0 to 1 with no slope at either end; h2 is 0 at both ends with slope 1 at the end.
        let h1 = s * s * (3 - 2 * s)
        let h2 = s * s * (s - 1)
        return spring(s).value + (1 - end.value) * h1 - end.velocity * h2
    }

    public struct Step: Sendable, Equatable {
        /// Seconds from the start of the glide.
        public var time: Double
        /// The frame to set, whole points.
        public var frame: CGRect
    }

    /// The frames from `start` to `end`, one every `1 / rate` seconds, the last exactly `end` at `duration`. Nothing to
    /// glide (the same frame, or no time) is a single step to `end`. With `area` (the visible frame of the screen the
    /// window goes to), every step is kept inside it as `clamped(_:from:to:within:)` says, so the overshoot never
    /// carries the window off the screen.
    public static func steps(
        from start: CGRect, to end: CGRect, within area: CGRect? = nil, duration: Double = duration,
        rate: Double = rate
    ) -> [Step] {
        let count = max(Int((duration * max(rate, 1)).rounded(.up)), 1)
        guard duration > 0, start != end else { return [Step(time: 0, frame: end)] }
        return (1...count).map { index in
            if index == count { return Step(time: duration, frame: end) }
            let time = Double(index) / rate
            let f = progress(at: time, duration: duration)
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { (a + (b - a) * f).rounded() }
            let minX = mix(start.minX, end.minX)
            let minY = mix(start.minY, end.minY)
            let maxX = mix(start.maxX, end.maxX)
            let maxY = mix(start.maxY, end.maxY)
            let frame = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            return Step(time: time, frame: area.map { clamped(frame, from: start, to: end, within: $0) } ?? frame)
        }
    }

    /// `frame` with each edge kept inside `area`: a window going to the left half stretches a little past its place
    /// and settles, but its left edge stops at the screen's. An edge whose start or target is itself outside `area` may
    /// go as far out as that, so a window that began half off the screen does not jump in at the first step.
    public static func clamped(_ frame: CGRect, from start: CGRect, to end: CGRect, within area: CGRect) -> CGRect {
        let minX = max(frame.minX, min(area.minX, start.minX, end.minX))
        let minY = max(frame.minY, min(area.minY, start.minY, end.minY))
        let maxX = min(frame.maxX, max(area.maxX, start.maxX, end.maxX))
        let maxY = min(frame.maxY, max(area.maxY, start.maxY, end.maxY))
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Whether a step from `from` to `to` sets the position before the size. A window that grows moves first, so the
    /// larger size fits where it now is; one that shrinks resizes first, so it is never pushed against a screen edge
    /// at its old size. Either way the system never clamps it.
    public static func positionFirst(from: CGRect, to: CGRect) -> Bool {
        to.width * to.height >= from.width * from.height
    }
}
