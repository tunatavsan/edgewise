import Foundation
import SwiftUI

/// One number of the HUD moving on a curve from `Motion`, as a function of time: where it is and how fast it goes at
/// any moment, from where it was aimed. The HUD's display link reads it at each frame's target time; snapshots and
/// filmstrips read it at any time they like, so a frame on disk is the frame on screen.
///
/// Aiming again mid-way starts from where the number is, with the speed it has, so an interrupted change turns
/// smoothly. Under Reduce Motion the same change is the 0.16 s crossfade instead (eased, no speed carried over).
struct MotionTrack {
    private(set) var target: Double
    private var from: Double
    private var startVelocity = 0.0
    private var start = 0.0
    private var curve: Motion.Curve?
    private var fades = false
    /// When the change has settled for good (within a hair of its target and slow), seconds on the same clock.
    private var settles = -Double.infinity
    /// What the change is called in the frame log ("card rise").
    private(set) var label: String

    init(_ value: Double, label: String = "") {
        target = value
        from = value
        self.label = label
    }

    /// Puts the number at `value` at once, without motion.
    mutating func set(_ value: Double, at time: Double) {
        target = value
        from = value
        startVelocity = 0
        start = time
        curve = nil
        fades = false
        settles = time
    }

    /// Sends the number to `target` on `curve`, from where it is at `time` and with the speed it has. With `calm`
    /// (Reduce Motion) it fades there in `Motion.crossfadeSeconds` instead. `kick` adds speed, units per second.
    /// `from` starts the change somewhere else than where the number is (keeping its speed): a jump the motion has to
    /// absorb, like a progress line whose song moved.
    mutating func aim(
        _ target: Double, _ curve: Motion.Curve, at time: Double, calm: Bool = false, kick: Double = 0,
        from origin: Double? = nil, label: String
    ) {
        let now = origin ?? value(at: time)
        let speed = calm ? 0 : velocity(at: time) + kick
        self.label = label
        guard abs(target - now) > 1e-9 || abs(speed) > 1e-6 else { return set(target, at: time) }
        from = now
        self.target = target
        start = time
        startVelocity = speed
        self.curve = curve
        fades = calm
        if calm {
            settles = time + Motion.crossfadeSeconds
            return
        }
        let distance = target - now
        // Settled: within 0.1 % of the distance (or a thousandth of a unit) and its speed spent.
        let epsilon = max(abs(distance), abs(speed) * 0.05, 0.001) * 0.001
        let duration = curve.spring.settlingDuration(target: distance, initialVelocity: speed, epsilon: epsilon)
        settles = time + min(max(duration, 0.02), 3)
    }

    /// Aims only when `target` is not where the number is already going.
    mutating func follow(_ target: Double, _ curve: Motion.Curve, at time: Double, calm: Bool, label: String) {
        guard abs(target - self.target) > 1e-9 else { return }
        aim(target, curve, at: time, calm: calm, label: label)
    }

    func value(at time: Double) -> Double {
        guard let curve, time < settles else { return target }
        let elapsed = max(time - start, 0)
        if fades {
            let share = min(elapsed / Motion.crossfadeSeconds, 1)
            let eased = share * share * (3 - 2 * share)
            return from + (target - from) * eased
        }
        return from + curve.spring.value(target: target - from, initialVelocity: startVelocity, time: elapsed)
    }

    func velocity(at time: Double) -> Double {
        guard let curve, time < settles, !fades else { return 0 }
        return curve.spring.velocity(target: target - from, initialVelocity: startVelocity, time: max(time - start, 0))
    }

    /// Still on its way at `time`.
    func isMoving(at time: Double) -> Bool { curve != nil && time < settles }

    /// When it settles; nil when at rest.
    var settleTime: Double? { curve == nil ? nil : settles }
}

/// Numbers that run ahead of or behind a 0…1 motion, shared by the HUD's views.
enum Ramp {
    /// `value` clamped to 0…1.
    static func unit(_ value: Double) -> Double { min(max(value, 0), 1) }

    /// 0 until `value` reaches `begin`, 1 from `end` on, straight in between.
    static func between(_ value: Double, _ begin: Double, _ end: Double) -> Double {
        unit((value - begin) / max(end - begin, 1e-6))
    }

    static func mix(_ a: Double, _ b: Double, _ share: Double) -> Double { a + (b - a) * share }

    static func mix(_ a: CGFloat, _ b: CGFloat, _ share: Double) -> CGFloat { a + (b - a) * CGFloat(share) }

    static func mix(_ a: CGRect, _ b: CGRect, _ share: Double) -> CGRect {
        CGRect(
            x: mix(a.minX, b.minX, share), y: mix(a.minY, b.minY, share), width: mix(a.width, b.width, share),
            height: mix(a.height, b.height, share))
    }
}
