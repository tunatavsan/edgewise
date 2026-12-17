import Foundation
import EdgewiseCore
import Synchronization
import os

private let hapticsLog = Logger(subsystem: "com.tavsan.edgewise", category: "haptics")

/// Plays cues on the trackpad's haptic engine. The AppKit haptic performer stays silent for an app that is never
/// frontmost, which a menu bar app almost always is, so the actuator is driven directly. The framework spends an
/// opened handle after one actuation, so every cue creates, opens, actuates and closes, on a private queue: the
/// caller never waits, and a stuck actuator can delay only later cues, which are dropped once a few are waiting.
final class TrackpadHaptics: HapticOutput, @unchecked Sendable {
    private struct State {
        var feedback = FeedbackSettings()
        /// 0: find the built-in trackpad's ID in IOKit when needed.
        var multitouchID: UInt64 = 0
        var lastStep: UInt64 = 0
        var lastLookup: UInt64 = 0
        var pending = 0
    }

    private let state = Mutex<State>(State())
    private let queue = DispatchQueue(label: "edgewise.haptics", qos: .userInteractive)
    private static let stepSpacing: UInt64 = 45_000_000
    private static let maximumPending = 3

    /// Uses this trackpad's actuator (from `TrackpadInfo.multitouchID`); 0 goes back to finding one.
    func attach(multitouchID: UInt64) {
        state.withLock { $0.multitouchID = multitouchID }
    }

    func configure(_ feedback: FeedbackSettings) {
        state.withLock { $0.feedback = feedback }
    }

    /// The waveform of the trackpad firmware's actuation table: 1, 3 and 5 are soft bumps, 4 adds a short tone, 6 is
    /// the strongest tap. Each cue is one notch firmer than the one before it, on the scale 1 < 5 < 4 < 6.
    static func waveform(for haptic: Haptic, strength: HapticStrength) -> Int32 {
        switch (haptic, strength) {
        case (.tick, _), (.detent, .light): 1
        case (.detent, .medium), (.mark, .light), (.confirm, .light): 5
        case (.detent, .strong), (.mark, .medium), (.limit, .light), (.confirm, .medium): 4
        case (.mark, .strong), (.limit, .medium), (.limit, .strong), (.confirm, .strong): 6
        }
    }

    func play(_ haptic: Haptic) {
        let now = DispatchTime.now().uptimeNanoseconds
        let job = state.withLock { current -> (UInt64, Int32)? in
            guard current.feedback.haptics, current.pending < Self.maximumPending else { return nil }
            // Steps come fast in a flick; one buzz is enough. Ends and actions always play.
            if haptic == .tick || haptic == .detent || haptic == .mark {
                guard now &- current.lastStep > Self.stepSpacing || now < current.lastStep else { return nil }
                current.lastStep = now
            }
            var identifier = current.multitouchID
            if identifier == 0, now &- current.lastLookup > 2_000_000_000 || current.lastLookup == 0 {
                current.lastLookup = now
                identifier = TrackpadRecord.preferred(from: TrackpadRecord.all())?.multitouchID ?? 0
                current.multitouchID = identifier
            }
            guard identifier != 0 else { return nil }
            current.pending += 1
            return (identifier, Self.waveform(for: haptic, strength: current.feedback.strength))
        }
        guard let (identifier, waveform) = job else { return }
        queue.async { [self] in
            defer { state.withLock { $0.pending -= 1 } }
            if !Self.actuate(multitouchID: identifier, waveform: waveform) {
                // The pad may have been re-created: look it up again next time.
                state.withLock { if $0.multitouchID == identifier { $0.multitouchID = 0 } }
            }
        }
    }

    private static func actuate(multitouchID: UInt64, waveform: Int32) -> Bool {
        let framework = Multitouch.shared
        guard let create = framework.actuatorCreate, let open = framework.actuatorOpen,
            let actuate = framework.actuatorActuate, let close = framework.actuatorClose,
            let actuator = create(multitouchID)?.takeRetainedValue(), open(actuator) == 0
        else { return false }
        defer { _ = close(actuator) }
        return actuate(actuator, waveform, 0, 0, 0) == 0
    }

    /// For `--devices`: whether an actuator object can be created for the built-in trackpad. Nothing is opened or
    /// actuated.
    static func canCreateActuator(multitouchID: UInt64) -> Bool {
        guard let create = Multitouch.shared.actuatorCreate else { return false }
        return create(multitouchID)?.takeRetainedValue() != nil
    }
}
