import Foundation
import Synchronization

/// Carries HUD updates from any thread to the HUD on the main actor, with at most one main-actor hop per display
/// frame. While a hop is pending only the newest update of each kind waits; the kinds keep the order in which they
/// last arrived, so a level followed by its hide is still drawn as a level, then a hide.
///
/// Every update to the HUD goes through one relay (the main actor's own too), so one sent directly can never be
/// overtaken by an older one still waiting here.
final class HUDRelay: Sendable {
    private struct Pending {
        var updates: [HUDUpdate] = []
        var scheduled = false
        var lastHop = -Double.infinity
    }

    private let pending = Mutex(Pending())
    private let deliver: @MainActor @Sendable (HUDUpdate) -> Void
    /// The HUD draws at up to 120 Hz.
    static let frameSeconds = 1.0 / 120

    init(deliver: @escaping @MainActor @Sendable (HUDUpdate) -> Void) {
        self.deliver = deliver
    }

    /// Queues `update` for the HUD. Returns at once on any thread.
    func send(_ update: HUDUpdate) {
        let now = ProcessInfo.processInfo.systemUptime
        let wait = pending.withLock { pending -> Double? in
            pending.updates.removeAll { $0.kind == update.kind }
            pending.updates.append(update)
            guard !pending.scheduled else { return nil }
            pending.scheduled = true
            return max(0, pending.lastHop + Self.frameSeconds - now)
        }
        guard let wait else { return }
        let hop: @Sendable () -> Void = { [self] in MainActor.assumeIsolated { drain() } }
        if wait > 0.000_5 {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: hop)
        } else {
            DispatchQueue.main.async(execute: hop)
        }
    }

    @MainActor private func drain() {
        let now = ProcessInfo.processInfo.systemUptime
        let updates = pending.withLock { pending -> [HUDUpdate] in
            let taken = pending.updates
            pending.updates = []
            pending.scheduled = false
            pending.lastHop = now
            return taken
        }
        for update in updates { deliver(update) }
    }
}

extension HUDUpdate {
    /// Updates of one kind replace each other while they wait.
    fileprivate var kind: Int {
        switch self {
        case .level: 0
        case .media: 1
        case .scrub: 2
        case .toast: 3
        case .hide: 4
        case .placement: 5
        }
    }
}
