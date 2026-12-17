import CoreGraphics
import Foundation

/// A window gliding from where it is to where it goes, planned without any window: the frames to set and when.
public enum WindowGlide {
    /// How long a glide takes, seconds: long enough to see where the window went, short enough not to wait for it.
    public static let duration = 0.28
    /// Steps per second. Every step is two Accessibility calls answered by the window's app, which then redraws at the
    /// new size; 60 a second is what apps keep up with, a 120 Hz display's rate is not.
    public static let rate = 60.0
    /// A step taking longer than this (milliseconds) means the app cannot keep up: the glide stops and the window jumps
    /// to its target.
    public static let slowStepMilliseconds = 40.0
    /// How sharp the critically damped curve is: `stiffness * duration` natural periods fit in the glide, so the curve
    /// is within 0.3 % of the end before it is snapped there.
    static let stiffness = 8.0

    /// Progress 0...1 at `t` seconds of a glide lasting `duration`: a critically damped spring released at rest,
    /// x(t) = 1 - (1 + wt)e^(-wt), scaled so it is exactly 1 at the end. It never overshoots and never goes back.
    public static func progress(at t: Double, duration: Double = duration) -> Double {
        guard duration > 0 else { return 1 }
        let clamped = min(max(t / duration, 0), 1)
        func spring(_ s: Double) -> Double {
            let w = stiffness * s
            return 1 - (1 + w) * exp(-w)
        }
        return spring(clamped) / spring(1)
    }

    public struct Step: Sendable, Equatable {
        /// Seconds from the start of the glide.
        public var time: Double
        /// The frame to set, whole points.
        public var frame: CGRect
    }

    /// The frames from `start` to `end`, one every `1 / rate` seconds, the last exactly `end` at `duration`. Nothing to
    /// glide (the same frame, or no time) is a single step to `end`.
    public static func steps(
        from start: CGRect, to end: CGRect, duration: Double = duration, rate: Double = rate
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
            return Step(time: time, frame: CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
        }
    }

    /// Whether a step from `from` to `to` sets the position before the size. A window that grows moves first, so the
    /// larger size fits where it now is; one that shrinks resizes first, so it is never pushed against a screen edge
    /// at its old size. Either way the system never clamps it.
    public static func positionFirst(from: CGRect, to: CGRect) -> Bool {
        to.width * to.height >= from.width * from.height
    }
}
