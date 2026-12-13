import Foundation
import KenarCore

/// What the level HUD shows. The engine and the media keys send it; `HUD.swift` draws it. This is the whole contract
/// between the two: the HUD reads nothing else from the engine.
struct HUDState: Sendable, Equatable {
    enum Phase: Sendable, Equatable {
        /// A finger rests on an edge and nothing has changed yet: the HUD shows the current level.
        case peek
        /// The level is being changed by a slide or a key.
        case adjusting
    }

    var action: EdgeAction
    /// Position in the normal range, 0...1. Volume is shown as a whole number out of 100.
    var level: Double
    var muted = false
    /// False when the output cannot be changed (no settable volume, no built-in display).
    var available = true
    var phase: Phase = .adjusting
    /// Brightness only: the panel's luminance in nits right now; nil when it is not known.
    var nits: Double?
    /// How far, 0...1, the finger pulls past a wall: for brightness the top of the normal range (at 1 the boost snaps
    /// in), for volume the top or the headphone limit. A wall the slide only ran into, and the headphone limit, stretch
    /// at most 0.4 and spring back; only a slide that started at the brightness wall reaches 1. The HUD should show it
    /// as an elastic stretch against a limit. 0 when not pulling.
    var stretch: Double = 0
    /// Brightness only: position inside the boost range, 0 at the system's cap and 1 at the panel's peak (1600 nits).
    /// nil while the boost is off. It turns non-nil at the moment the boost snaps in.
    var boost: Double?
    /// Boost only: the most the panel can show right now, in nits, when that is below the peak (heat, ambient light,
    /// headroom not open yet). The readout never goes past it; the HUD can mark the range as limited. nil otherwise.
    var ceiling: Double?
    /// Volume only: the headphone limit as a level (0.7 for 70), while a slide or key is held at it or below it.
    var cap: Double?
    /// Brightness only: why the boost will not turn on right now ("Battery low", "Too warm"), while the finger is at
    /// the wall. The HUD shows it in place of the reading, so pushing into a wall that gives nothing is explained.
    var note: String?
}

enum HUDUpdate: Sendable, Equatable {
    case show(HUDState)
    case hide(immediately: Bool)
}

extension HUDState {
    /// Brightness states get the panel's nits: the boost's aim while it is on, else the panel's reading now.
    /// A detent's own number, set by the engine, is kept.
    @MainActor func withLiveNits() -> HUDState {
        guard action == .brightness else { return self }
        var state = self
        if boost != nil {
            state.ceiling = Boost.shared.ceiling
            if let limit = state.ceiling, let shown = state.nits { state.nits = min(shown, limit) }
        }
        guard state.nits == nil else { return state }
        var nits = boost.flatMap { Boost.shared.nits(at: $0) } ?? Brightness.recentWhiteNits()
        if let limit = state.ceiling, let shown = nits { nits = min(shown, limit) }
        // Fifties (tens under 100): the reading never rests on 599 or 456.
        state.nits = nits.map { NitsReadout.rounded($0) }
        return state
    }
}

/// The song card: what Spotify is playing, shown when the song changes by itself and after a bottom-edge gesture
/// (a skip, a pause, a resume). A pause or seek made elsewhere shows nothing. The card arrives first without its
/// cover and again, same `reason`, once the cover has loaded.
struct TrackCard: Sendable, Equatable {
    enum Reason: String, Sendable {
        /// The song changed by itself.
        case changed
        /// The user skipped to the next or the previous song.
        case next, previous
        /// The user paused or resumed.
        case paused, resumed
    }

    /// Spotify's track URI; a new one is a new song.
    var id: String
    var title: String
    var artist: String
    var album: String
    var playing: Bool
    /// Seconds; nil when Spotify did not say.
    var duration: Double?
    /// Seconds into the song at `stamp`; nil when Spotify did not say. While playing it runs on from there.
    var position: Double?
    var stamp: Date
    /// The album cover, 300 × 300 JPEG; nil until it has loaded, or offline.
    var artwork: Data?
    var reason: Reason
    /// The cover's own colour, leaning to its most vivid parts, for a glow or a tint; nil until the cover has loaded.
    var accent: Colour? = nil
    /// Which way the finger flicked to change the song (+1 right, -1 left): the cover and words follow it, whichever
    /// song the flick plays. Nil when no flick caused the change.
    var side: Double? = nil

    /// sRGB, 0...1.
    struct Colour: Sendable, Equatable {
        var red: Double
        var green: Double
        var blue: Double
    }
}
