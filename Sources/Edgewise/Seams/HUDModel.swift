import Foundation
import EdgewiseCore

// The HUD's contract. The engine sends `HUDUpdate`s; the HUD draws them and reads nothing else from the engine.
// It runs on the main actor; updates arrive coalesced to at most one per display frame.

/// The level display for an edge slide or a volume or brightness key.
struct LevelHUD: Sendable, Equatable {
    enum Phase: Sendable, Equatable {
        /// A finger rests on an edge and nothing changed yet: the current level is shown.
        case peek
        /// The level is being changed.
        case adjusting
    }

    var action: EdgeAction
    /// Position in the normal range, 0...1. Volume is shown as a whole number out of 100.
    var level: Double
    var muted = false
    /// False when the output cannot be changed (no settable volume, no built-in display).
    var available = true
    var phase: Phase = .adjusting
    /// Brightness only: the panel's white in nits right now, already rounded for display (fifties above 100, tens
    /// below); nil when unknown, then the HUD shows percent.
    var nits: Double?
    /// How far, 0...1, the finger pulls past a wall (the top of the brightness range, the top of the volume range or
    /// the headphone limit). Shown as an elastic stretch; only a slide that started at the brightness wall reaches 1,
    /// where the boost snaps in. 0 when not pulling.
    var stretch: Double = 0
    /// Brightness only: position inside the XDR boost range, 0 at the system's cap and 1 at the panel's peak; nil
    /// while the boost is off.
    var boost: Double?
    /// Boost only: the most the panel can show right now, in nits, when below its peak; nil otherwise.
    var ceiling: Double?
    /// Volume only: the headphone limit as a level (0.7 for 70) while held at or below it.
    var cap: Double?
    /// Why the boost will not turn on ("Battery low", "Too warm", "In use"), while the finger is at the wall.
    var note: String?
    /// The output's name when it is worth saying ("AirPods Pro"); nil for the built-in speakers and display.
    var device: String?
}

/// The media card: what is playing, after a bottom-strip gesture or when the item changes by itself.
struct MediaHUD: Sendable, Equatable {
    enum Reason: Sendable, Equatable {
        /// The item changed by itself.
        case changed
        /// A flick or tap moved to the next or previous item.
        case next, previous
        case paused, resumed
        /// A skip tap. `total` adds up taps in a row (+10, +20, -10 …) for as long as the card stays up.
        case skipped(total: Double)
        /// The command could not be carried out ("Nothing is playing", "This player can’t skip").
        case failed(String)
    }

    /// nil when nothing is playing (shown with `failed`).
    var item: NowPlaying?
    var reason: Reason
    /// Which way the finger moved to cause this (+1 right, -1 left), so motion can follow it; nil for none.
    var side: Double?
    /// Where playback will be after a skip that is still on its way, seconds; nil when it follows `item`.
    var targetPosition: Double?
}

/// The top-edge app switcher (or tab switcher) strip.
struct ScrubHUD: Sendable, Equatable {
    struct Item: Sendable, Equatable, Identifiable {
        /// Bundle identifier for an app, or an opaque id for a tab.
        var id: String
        var title: String
        /// For an app, the HUD loads its icon from the bundle identifier.
        var isApp: Bool
    }

    enum Phase: Sendable, Equatable {
        /// The finger is resting and the strip is ready; nothing selected yet beyond the current item.
        case armed
        case scrubbing
        /// Lifted: the selected item is being activated; the strip leaves.
        case committed
        case cancelled
    }

    var items: [Item]
    /// Index of the selected item.
    var selected: Int
    /// Fractional progress toward the next item (-1...1), so the highlight can lead the finger smoothly between
    /// steps.
    var lead: Double
    var phase: Phase
}

/// A brief confirmation of a discrete action (a corner double tap, an action without a card of its own).
struct ActionToast: Sendable, Equatable {
    var symbol: String
    var title: String
    /// Shown dimmed with a reason when the action could not be performed.
    var failure: String?
}

enum HUDUpdate: Sendable, Equatable {
    case level(LevelHUD)
    case media(MediaHUD)
    case scrub(ScrubHUD)
    case toast(ActionToast)
    case hide(immediately: Bool)
}

/// Draws HUD updates. Implemented by the HUD; the engine holds one.
@MainActor protocol HUDPresenting: AnyObject {
    func apply(_ update: HUDUpdate)
    /// Settings that change how the HUD looks (position, glass, card on or off, hide delay).
    func configure(_ appearance: AppearanceSettings)
}
