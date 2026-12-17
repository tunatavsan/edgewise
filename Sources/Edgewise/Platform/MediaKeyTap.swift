import AppKit
import CoreGraphics
import Foundation
import os

/// A volume, mute or brightness key press from the keyboard.
struct MediaKeyPress: Sendable, Equatable {
    enum Key: Sendable, Equatable {
        case volumeUp, volumeDown, mute, brightnessUp, brightnessDown
    }

    var key: Key
    /// Option and Shift held: the system's fine step.
    var fine: Bool
    /// The key is being held and auto-repeating.
    var isRepeat: Bool
}

/// Captures the keyboard's volume, mute and brightness keys before the system does, so Edgewise's HUD shows in place of
/// the system's. Needs Accessibility; the tap is built when it is granted and again whenever it is lost.
///
/// `handler` runs on the tap's thread for each key press and returns true when Edgewise served the key (it is then
/// swallowed, and so is its release). It must return quickly and never wait for the main thread: do the work on
/// another queue and answer from what is known already. A key the handler declines goes to the system untouched.
/// v1 waited on the main thread for every key; a stall there made macOS disable the tap and the key leaked.
final class MediaKeyTap: @unchecked Sendable {
    typealias Handler = @Sendable (MediaKeyPress) -> Bool

    private final class Core: @unchecked Sendable {
        let handler: Handler
        /// Key codes whose press was served; tap thread only.
        var consumed: Set<Int> = []

        init(handler: @escaping Handler) { self.handler = handler }

        func handle(_ event: CGEvent) -> Bool {
            // Subtype 8 carries the media keys; other system-defined events (power key, clicks) pass at once.
            guard let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else { return false }
            let data = ns.data1
            let code = (data & 0xFFFF_0000) >> 16
            let flags = data & 0xFFFF
            let down = (flags & 0xFF00) >> 8 == 0x0A
            let key: MediaKeyPress.Key
            switch code {
            case 0: key = .volumeUp
            case 1: key = .volumeDown
            case 2: key = .brightnessUp
            case 3: key = .brightnessDown
            case 7: key = .mute
            default: return false
            }
            // A release follows its press: once the press was served, the release is too.
            guard down else { return consumed.remove(code) != nil }
            let modifiers = ns.modifierFlags
            let press = MediaKeyPress(
                key: key, fine: modifiers.contains(.option) && modifiers.contains(.shift), isRepeat: flags & 0x1 != 0)
            guard handler(press) else { return false }
            consumed.insert(code)
            return true
        }
    }

    private let tap: EventTap

    init(handler: @escaping Handler) {
        let core = Core(handler: handler)
        // NX_SYSDEFINED is event type 14.
        tap = EventTap(name: "media keys", types: [CGEventType(rawValue: 14)!]) { _, event in core.handle(event) }
    }

    var isActive: Bool { tap.isActive }
    func start() { tap.start() }
    func stop() { tap.stop() }
}
