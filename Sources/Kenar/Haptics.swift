import Foundation
import KenarCore

/// Plays trackpad ticks off the touch thread. Waveforms come from the trackpad firmware's actuation table:
/// 1, 3 and 5 are soft bumps, 4 adds a short tone, 6 is the strongest tap.
final class Haptics: @unchecked Sendable {
    private let queue = DispatchQueue(label: "kenar.haptics", qos: .userInteractive)
    private let lock = NSLock()
    private var actuator: Actuator?
    private var lastTick: UInt64 = 0

    var isAvailable: Bool { lock.withLock { actuator != nil } }

    func attach(multitouchID: UInt64) {
        let created = Actuator(multitouchID: multitouchID)
        lock.withLock { actuator = created }
    }

    func detach() {
        lock.withLock { actuator = nil }
    }

    enum Cue {
        /// A slide took hold.
        case start
        /// One volume step, or a brightness detent.
        case detent
        /// A volume step on a quarter: 25, 50 or 75 %.
        case mark
        /// The level reached an end.
        case limit
    }

    /// Each cue is one notch firmer than the one before it, on the scale 1 < 5 < 4 < 6.
    static func waveform(for cue: Cue, strength: HapticStrength) -> Int32 {
        switch (cue, strength) {
        case (.start, _), (.detent, .light): 1
        case (.detent, .medium), (.mark, .light): 5
        case (.detent, .strong), (.mark, .medium), (.limit, .light): 4
        case (.mark, .strong), (.limit, .medium), (.limit, .strong): 6
        }
    }

    /// Plays a cue unless a step tick played in the last 45 ms, so a fast flick over many steps never buzzes. The end
    /// tick always plays: it must not be lost to the step tick just before it.
    func play(_ cue: Cue, strength: HapticStrength) {
        let ready = lock.withLock { () -> Actuator? in
            let now = DispatchTime.now().uptimeNanoseconds
            if cue != .limit {
                guard now &- lastTick > 45_000_000 || now < lastTick else { return nil }
            }
            lastTick = now
            return actuator
        }
        guard let actuator = ready else { return }
        let waveform = Self.waveform(for: cue, strength: strength)
        queue.async { actuator.actuate(waveform) }
    }
}
