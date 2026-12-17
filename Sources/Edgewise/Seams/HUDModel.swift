import CoreGraphics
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
    /// Volume only: where the sound goes, by name ("MacBook Pro Speakers", "AirPods Pro"), always shown next to the
    /// level; nil for brightness.
    var device: String?
    /// Volume only: what kind of output `device` is, for its icon.
    var deviceKind: OutputKind?
}

/// What kind of output the sound goes to.
enum OutputKind: Sendable, Equatable {
    /// The Mac's own speakers.
    case speakers
    /// AirPods of any model.
    case airPods
    /// Headphones: wired, or Bluetooth headphones other than AirPods.
    case headphones
    /// A display's speakers (HDMI, DisplayPort, Thunderbolt display).
    case display
    /// Anything else: USB, Bluetooth or AirPlay speakers, an interface.
    case external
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
        /// For an item that is not an app (an output device), an SF Symbol name for it.
        var symbol: String? = nil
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

/// The top-edge window placement: the nine choices, the one the finger points at, and where the window in front will
/// go when the finger lifts. The finger rests in the top strip, then moves like a joystick from where it rested.
struct PlacementHUD: Sendable, Equatable {
    /// Where a choice puts the window. The HUD draws each choice's picture from its target (`targets[i]` within
    /// `screen`), so a new layout needs no new drawing.
    enum Layout: String, Sendable, Equatable, CaseIterable {
        case leftHalf, fill, rightHalf
        case leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds
        case topHalf, bottomHalf, topLeft, topRight, bottomLeft, bottomRight
        /// A smaller window in the middle of the screen.
        case center
        /// Back to the frame the window had before Edgewise last placed it; the HUD marks it with a restore glyph.
        case restore

        /// The three the strip offered first; kept until the engine offers its own list.
        static let standard: [Layout] = [.leftHalf, .fill, .rightHalf]

        var title: String {
            switch self {
            case .leftHalf: "Left half"
            case .fill: "Fill"
            case .rightHalf: "Right half"
            case .leftThird: "Left third"
            case .centerThird: "Center third"
            case .rightThird: "Right third"
            case .leftTwoThirds: "Left two thirds"
            case .rightTwoThirds: "Right two thirds"
            case .topHalf: "Top half"
            case .bottomHalf: "Bottom half"
            case .topLeft: "Top left"
            case .topRight: "Top right"
            case .bottomLeft: "Bottom left"
            case .bottomRight: "Bottom right"
            case .center: "Center"
            case .restore: "Restore"
            }
        }
    }

    /// The nine choices, always in this order (`PlacementPad.Choice`): 0 the middle (`fill`, `restore` or `center`:
    /// what holding still and lifting does for this window), 1 `leftHalf`, 2 `rightHalf`, 3 `topHalf`,
    /// 4 `bottomHalf`, 5 `topLeft`, 6 `topRight`, 7 `bottomLeft`, 8 `bottomRight`.
    var layouts: [Layout]
    /// Index of the choice the finger points at; 0 (the middle) until it moves out of the dead zone.
    var selected: Int
    /// Fractional progress toward the neighbouring layout (-1...1), so the highlight and the preview lead the finger.
    /// Zero when the layouts are chosen by direction (`pointer`) rather than along a strip.
    var lead: Double
    /// Where the finger is from where it rested, as a share of the distance that picks a direction (x right, y up;
    /// within the unit circle is the middle): the dot the HUD's little screen shows under the finger. Zero when it
    /// has not moved.
    var pointer: CGVector = .zero
    var phase: ScrubHUD.Phase
    /// Where the window in front lands for each layout (same order as `layouts`), in AppKit screen coordinates (origin
    /// at the bottom left of the primary display), on the screen that holds that window. Empty when nothing can be
    /// placed.
    var targets: [CGRect]
    /// The visible frame of that screen (below the menu bar, beside the Dock), same coordinates; nil when unknown.
    var screen: CGRect?
    /// The app whose window will move ("Notes"); nil when there is none.
    var appName: String?
    /// Why nothing can be placed ("No window to place", "Needs Accessibility"); shown in place of the preview.
    var failure: String?
}

/// A brief confirmation of a discrete action (a corner double tap, an action without a card of its own).
struct ActionToast: Sendable, Equatable {
    var symbol: String
    var title: String
    /// Shown dimmed with a reason when the action could not be performed.
    var failure: String?
    /// The top corner whose double tap caused it, so the toast appears there; nil for anything else.
    var corner: Corner? = nil
}

enum HUDUpdate: Sendable, Equatable {
    case level(LevelHUD)
    case media(MediaHUD)
    case scrub(ScrubHUD)
    case placement(PlacementHUD)
    case toast(ActionToast)
    case hide(immediately: Bool)
}

/// Draws HUD updates. Implemented by the HUD; the engine holds one.
@MainActor protocol HUDPresenting: AnyObject {
    func apply(_ update: HUDUpdate)
    /// Settings that change how the HUD looks (position, glass, card on or off, hide delay).
    func configure(_ appearance: AppearanceSettings)
}
