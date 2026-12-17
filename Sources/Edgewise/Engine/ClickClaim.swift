import Foundation
import Synchronization

/// Whether a left mouse-down is the click macOS made of a tap Edgewise used, so the tap-click guard takes it back.
/// The engine queue writes; the guard's event-tap thread reads. Nothing here waits: the answer comes from what the
/// engine has already seen (Edgewise 1's rules, without its wait):
///
/// - the tap acted (it had a binding that will do something) and lifted at most `windowSeconds` before the click;
/// - no finger is on the trackpad: a tap's click comes after the finger has left, a physical press has it down;
/// - tap to click is on (otherwise every click is a press);
/// - each tap owes at most one click.
///
/// A click that arrives before the engine has handled the lifting frame goes through as an ordinary click.
final class ClickClaim: Sendable {
    static let windowSeconds = 0.15

    private struct State {
        var owedAt: Double?
        var fingersDown = 0
    }

    private let state = Mutex(State())

    /// A tap that will act has just lifted. Engine queue.
    func owe(at uptime: Double = ProcessInfo.processInfo.systemUptime) {
        state.withLock { $0.owedAt = uptime }
    }

    /// Fingers on the trackpad in the newest frame, lifting ones not counted. Engine queue.
    func setFingersDown(_ count: Int) {
        state.withLock { $0.fingersDown = count }
    }

    /// Forgets an owed click (the engine stopped, or was reset).
    func clear() {
        state.withLock { $0 = State() }
    }

    /// The guard's question for a left mouse-down: true takes the click back. Event-tap thread; never waits.
    func take(tapToClick: Bool, at uptime: Double = ProcessInfo.processInfo.systemUptime) -> Bool {
        state.withLock { current in
            guard let owed = current.owedAt else { return false }
            current.owedAt = nil
            let age = uptime - owed
            return tapToClick && age >= 0 && age <= Self.windowSeconds && current.fingersDown == 0
        }
    }
}

/// The top-edge scrub's position: which item the finger is on, and how far it leads toward the next.
enum ScrubMath {
    /// `count` is the number of items for the app switcher, nil for tabs (steps either way, no ends).
    static func position(millimetres: Double, step: Double, count: Int?) -> (index: Int, lead: Double) {
        let raw = millimetres / max(step, 1)
        var index = Int(raw.rounded())
        if let count {
            index = min(max(index, 0), max(count - 1, 0))
        } else {
            index = min(max(index, -maxTabSteps), maxTabSteps)
        }
        return (index, min(max(raw - Double(index), -1), 1))
    }

    /// A tab scrub moves at most this many tabs.
    static let maxTabSteps = 40
}
