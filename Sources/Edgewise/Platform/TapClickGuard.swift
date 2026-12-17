import CoreGraphics
import Foundation
import Synchronization
import os

private let guardLog = Logger(subsystem: "com.tavsan.edgewise", category: "taps")

/// Takes back the click macOS makes of a bottom-edge tap that Edgewise used, when tap to click is on, so tapping for
/// music never clicks whatever is under the pointer (a game's fire button, a link). Physical presses always go
/// through. Runs on its own event tap thread, so a busy main thread never delays a click.
///
/// The decision belongs to the engine, which knows whether a tap was just used: `claim` is called on this thread
/// for every left mouse-down, with the trackpad's tap to click setting, and returns true to take the click back. It
/// answers from what the engine has already seen and never waits.
final class TapClickGuard: @unchecked Sendable {
    typealias Claim = @Sendable (_ tapToClick: Bool) -> Bool

    /// State used on the tap thread only (and the setting, which a timer updates).
    private final class Core: @unchecked Sendable {
        let claim: Claim
        let tapToClick = Mutex<Bool>(true)
        /// The mouse-up of a click taken back is taken back too, if it comes this soon.
        var swallowUpUntil = 0.0
        static let upWindow = 0.6
        static let slowClaimSeconds = 0.06

        init(claim: @escaping Claim) { self.claim = claim }

        func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
            let now = ProcessInfo.processInfo.systemUptime
            switch type {
            case .leftMouseDown:
                let taken = claim(tapToClick.withLock { $0 })
                let spent = ProcessInfo.processInfo.systemUptime - now
                if spent > Self.slowClaimSeconds {
                    guardLog.notice("the click decision took \(Int(spent * 1000), privacy: .public) ms")
                }
                if taken {
                    swallowUpUntil = now + Self.upWindow
                    return true
                }
                // A press that goes through must have its release go through, whatever came before it.
                swallowUpUntil = 0
                return false
            case .leftMouseUp:
                guard now < swallowUpUntil else { return false }
                swallowUpUntil = 0
                return true
            default:
                return false
            }
        }
    }

    private let core: Core
    private let tap: EventTap
    private let refresh = Mutex<DispatchSourceTimer?>(nil)

    init(claim: @escaping Claim) {
        let core = Core(claim: claim)
        self.core = core
        tap = EventTap(name: "tap-click guard", types: [.leftMouseDown, .leftMouseUp]) { type, event in
            core.handle(type, event)
        }
    }

    var isActive: Bool { tap.isActive }

    func start() {
        tap.start()
        refresh.withLock { timer in
            guard timer == nil else { return }
            // The preference read is IPC to cfprefsd: it runs here, never on the tap thread, so a stuck daemon
            // cannot stall a click.
            let created = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            created.schedule(deadline: .now(), repeating: 5)
            created.setEventHandler { [core] in
                // Read first, then lock: the lock is held only for the store, never across the IPC.
                let enabled = Self.tapToClickEnabled()
                core.tapToClick.withLock { $0 = enabled }
            }
            created.resume()
            timer = created
        }
    }

    func stop() {
        tap.stop()
        refresh.withLock { timer in
            timer?.cancel()
            timer = nil
        }
    }

    /// Tap to click, from the built-in trackpad's settings and the Bluetooth one's: on when either is on, and when
    /// neither can be read, so a tap's click is still taken back.
    static func tapToClickEnabled() -> Bool {
        var known = false
        for domain in ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"] {
            CFPreferencesAppSynchronize(domain as CFString)
            guard let value = CFPreferencesCopyAppValue("Clicking" as CFString, domain as CFString) as? NSNumber
            else { continue }
            known = true
            if value.boolValue { return true }
        }
        return !known
    }
}
