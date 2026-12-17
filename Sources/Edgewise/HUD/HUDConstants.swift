import CoreGraphics
import Foundation

// Every size, timing and spring of the HUD, in one place. Sizes are points, times seconds.

/// The panel the island floats in, and where the island stands inside it.
enum PanelLayout {
    /// Room around the largest island for the glass's own shadow.
    static let margin: CGFloat = 26
    /// The island never reaches further than this from the panel's centre line, on either side: the widest strip,
    /// or the level plate's right half with its furthest boost reach.
    static let halfReach: CGFloat = max(
        ScrubLayout.width(visible: ScrubLayout.maxVisible) / 2, LevelLayout.width / 2 + LevelLayout.maxReach,
        CardLayout.size.width / 2, ToastLayout.maxWidth / 2)
    static let tallest: CGFloat = max(CardLayout.size.height, ScrubLayout.height, LevelLayout.captionHeight)
    static let size = CGSize(width: ((halfReach + margin) * 2).rounded(.up), height: (tallest + margin * 2).rounded(.up))

    /// Gap above the Dock or another bar along the bottom edge, and the least distance from the screen's bottom.
    static let dockGap: CGFloat = 14
    static let bottomInset: CGFloat = 44
}

/// The level plate: a glyph, one bar of light and the value.
enum LevelLayout {
    static let width: CGFloat = 300
    static let height: CGFloat = 46
    /// With a line above the bar for the output's name or a note.
    static let captionHeight: CGFloat = 62
    static let radius: CGFloat = 15
    static let captionRadius: CGFloat = 19

    static let leading: CGFloat = 15
    static let trailing: CGFloat = 16
    static let glyphBox: CGFloat = 22
    static let glyphSize: CGFloat = 14.5
    static let glyphGap: CGFloat = 11
    static let valueGap: CGFloat = 14
    /// The caption's baseline from the plate's top, and the bar row's centre from the plate's bottom, with a caption.
    static let captionBaseline: CGFloat = 21
    static let rowFromBottom: CGFloat = 21

    static let restingBar: CGFloat = 3
    static let litBar: CGFloat = 5
    /// The bar thins by this share at a full pull.
    static let pullThinning: CGFloat = 0.28
    /// The bloom: the lit bar again as light, blurred by `blur`, at `strength`. Close and wide.
    static let bloom: [(blur: CGFloat, strength: Double)] = [(2.5, 0.55), (9, 0.5)]
    /// The bloom at the bottom of the range, as a share of the bloom at the top.
    static let bloomFloor = 0.45

    /// How far a full pull stretches the plate to the right, and how much it thins top and bottom doing so.
    static let pullTravel: CGFloat = 20
    static let pullSqueeze: CGFloat = 1.5
    /// The boost opens the plate by `boostOpen`, then by `boostGrow` more across the boost range.
    static let boostOpen: CGFloat = 24
    static let boostGrow: CGFloat = 82
    static let maxReach: CGFloat = 116
    /// The bar turns fully warm this far past the mark.
    static let warmSpan: CGFloat = 100
}

/// The song card.
enum CardLayout {
    static let size = CGSize(width: 384, height: 100)
    static let radius: CGFloat = 24
    static let inset: CGFloat = 12
    static let cover: CGFloat = 76
    /// Concentric with the card's corner.
    static let coverRadius: CGFloat = radius - inset
    static let textGap: CGFloat = 14
    static let trailing: CGFloat = 16
    /// Baselines of the title, the artist and the album, from the card's top.
    static let titleBaseline: CGFloat = 29
    static let artistBaseline: CGFloat = 47
    static let albumBaseline: CGFloat = 63
    /// A line longer than its room fades out over this much at its end; nothing is cut mid-letter or scrolled.
    static let fade: CGFloat = 26
    /// The progress line's centre from the card's bottom, its thickness, and its gaps to the times either side.
    static let progressFromBottom: CGFloat = 18
    static let progressThickness: CGFloat = 3
    static let progressGap: CGFloat = 8
    /// The playing app's icon on the cover's corner, and the ring of glass cut around it.
    static let badge: CGFloat = 24
    static let badgeRing: CGFloat = 2.5
    static let badgeOverhang: CGFloat = 5
    /// The skip chip: top right.
    static let chipHeight: CGFloat = 22
    static let chipPadding: CGFloat = 8
    static let chipGlyph: CGFloat = 10.5
    static let chipGap: CGFloat = 4
    /// The play and pause sign over the cover.
    static let signDisc: CGFloat = 38
    static let signWidth: CGFloat = 14
    static let signHeight: CGFloat = 16
    static let signBar: CGFloat = 4.6
    /// A change of song: how far a cover and words travel. A card coming up on its own: how far the words rise into
    /// place; going: how far they lift as they dissolve.
    static let travel: CGFloat = 24
    /// Covers travel this share of it: they swap within their own corner of the card.
    static let coverTravel: CGFloat = 0.5
    static let rise: CGFloat = 7
    static let lift: CGFloat = 5
    /// How far out of focus words are while they come and go, and how far a line moves when another takes its
    /// place (the artist giving way to a failure).
    static let wordsBlur: CGFloat = 4
    static let lineShift: CGFloat = 5
    /// The cover's colour as light over the glass.
    static let glowStrength = 0.36
    static let glowRadius: CGFloat = 170
    /// Songs on the card at most: the one on show and two still dissolving, for flicks faster than a change.
    static let depth = 3
}

/// The top-edge app (or tab) strip.
enum ScrubLayout {
    static let icon: CGFloat = 40
    static let pitch: CGFloat = 52
    static let paddingX: CGFloat = 12
    static let paddingTop: CGFloat = 12
    static let titleBaselineFromBottom: CGFloat = 13
    static let height: CGFloat = 86
    static let radius: CGFloat = 24
    static let maxVisible = 9
    static let highlight: CGFloat = 50
    static let highlightRadius: CGFloat = 14
    /// The highlight leans this share of a step toward the item the finger is heading for.
    static let leadShare = 0.3
    /// The icon the finger heads for grows by up to this share; the selected one stands this much larger.
    static let approachGrowth = 0.06
    static let selectedGrowth = 0.08
    static let popGrowth = 0.16
    /// Where the strip has more items than room, its ends fade over this much.
    static let edgeFade: CGFloat = 22

    static func width(visible: Int) -> CGFloat {
        CGFloat(max(visible, 1)) * pitch + paddingX * 2
    }
}

/// A brief confirmation.
enum ToastLayout {
    static let height: CGFloat = 46
    static let detailHeight: CGFloat = 60
    static let paddingX: CGFloat = 18
    static let symbolBox: CGFloat = 22
    static let symbolSize: CGFloat = 16
    static let gap: CGFloat = 10
    static let minWidth: CGFloat = 150
    static let maxWidth: CGFloat = 440
}

/// What gives way to legibility.
enum PlateLook {
    /// The soft dark behind the content, inset from the rim so the rim shows the desktop bending.
    static let scrimInset = CGSize(width: 8, height: 9)
    static let scrimSoftness: CGFloat = 8
    /// The plate where glass cannot draw: off screen (a stand-in), and under Reduce Transparency (opaque).
    static let standInShadow: CGFloat = 18
    static let solidWhite: CGFloat = 0.075
}

enum HUDTiming {
    /// Seconds a card stays when the song changed. A pause or resume says less and stays `brief` of it.
    static let cardHold = 3.5
    static let brief = 0.6
    /// A card after a skip tap, and a card saying a command failed.
    static let skipHold = 2.4
    static let failureHold = 2.4
    static let toastHold = 1.3
    static let toastFailureHold = 2.2
    /// A touch that never became a slide leaves sooner than the setting says.
    static let peekLinger = 0.45
    /// A pull nobody holds (a key pressed at the wall) stays out this long, then springs back.
    static let nudgeHold = 0.14

    /// A card coming up on its own: the glass first, the cover comes into focus `coverLead` after it, the words rise
    /// into place `wordsLead` after it. Coming out of another face the content waits `morphLead` more, so the two
    /// faces' content never overlap at full strength.
    static let coverLead = 0.05
    static let wordsLead = 0.08
    static let morphLead = 0.07
    /// A card going: the words lift and dissolve, the cover `coverAfterWords` after them, the glass
    /// `glassAfterWords` after them.
    static let coverAfterWords = 0.04
    static let glassAfterWords = 0.12
    /// A change of song: the words trail the cover by this much.
    static let swapLag = 0.035
    /// Another face's content comes in this long after the face it replaces starts to go.
    static let faceLead = 0.06

    /// A card a slide interrupted comes back after it only if this much of its time is left, and only while it is
    /// this fresh.
    static let returnAtLeast = 0.8
    static let staleAfter = 12.0
    /// The resumed sign stays this long, then dissolves.
    static let resumedSign = 0.55
    /// The strip after the finger lifts: a pick pops and goes, a cancel just goes.
    static let scrubCommitLinger = 0.2
    static let scrubCancelLinger = 0.06
    /// How often the glass's private settings are checked while it is on screen.
    static let glassMaintenance = 0.25
    /// The display link may not stand still longer than this between two frames of a spring.
    static let longestFrame = 1.0 / 20
}

enum HUDSprings {
    /// The level's fill: critically damped and short. Volume moves in steps and gets a longer glide; brightness comes
    /// continuously and only the gaps between updates are smoothed.
    static func follow(_ volume: Bool) -> Spring {
        volume ? Spring(response: 0.22, dampingRatio: 1) : Spring(response: 0.13, dampingRatio: 1)
    }
    /// Rest to lit when a slide begins, and back.
    static let wake = Spring(response: 0.3, dampingRatio: 0.85)
    /// The stretch under the finger, and a pull let go: back with one ring.
    static let pull = Spring(response: 0.1, dampingRatio: 1)
    static let release = Spring(response: 0.34, dampingRatio: 0.5)
    /// The boost breaking through: the plate snaps open with an overshoot, and its flash dies away.
    static let snap = Spring(response: 0.36, dampingRatio: 0.58)
    static let flash = Spring(response: 0.55, dampingRatio: 1)
    /// The stop at the panel's ceiling: slow, so a ceiling that lifts within a moment never shows.
    static let limit = Spring(response: 0.9, dampingRatio: 1)
    /// Everything else, and every move under Reduce Motion: no overshoot.
    static let settle = Spring(response: 0.3, dampingRatio: 1)

    /// The glass coming and going. Quick in: a finger on the edge should see the level at once.
    static let enter = Spring(response: 0.22, dampingRatio: 1)
    static let leave = Spring(response: 0.3, dampingRatio: 1)
    static let leaveNow = Spring(response: 0.14, dampingRatio: 1)
    /// The island changing shape into a card or a toast: a slight overshoot, like a live activity. Into a level or
    /// a strip, which answer a finger: quicker, without one.
    static let morph = Spring(response: 0.46, dampingRatio: 0.8)
    static let yield = Spring(response: 0.3, dampingRatio: 0.92)
    /// One face's content going and the next one's coming while the island changes shape.
    static let fadeOut = Spring(response: 0.16, dampingRatio: 1)
    static let fadeIn = Spring(response: 0.26, dampingRatio: 1)

    /// A card coming up on its own: the cover does not move, the words settle with a hint of give.
    static let arriveCover = Spring(response: 0.38, dampingRatio: 1)
    static let arriveWords = Spring(response: 0.42, dampingRatio: 0.8)
    static let depart = Spring(response: 0.26, dampingRatio: 1)
    /// One song's cover and words going and the next one's coming: glide to rest, never wobble.
    static let swap = Spring(response: 0.4, dampingRatio: 1)
    /// A late cover over its placeholder.
    static let cover = Spring(response: 0.24, dampingRatio: 1)
    /// Play and pause: the sign changes shape, the cover dims.
    static let sign = Spring(response: 0.32, dampingRatio: 0.78)
    /// The progress line gliding to where a skip will land.
    static let seek = Spring(response: 0.34, dampingRatio: 1)
    /// The skip chip: in, and the bounce of each tap (a kick of `chipKick` points per second of scale).
    static let chip = Spring(response: 0.3, dampingRatio: 0.82)
    static let chipPulse = Spring(response: 0.3, dampingRatio: 0.42)
    static let chipKick = 5.6
    /// A failed command: the card shakes its head once.
    static let shake = Spring(response: 0.11, dampingRatio: 0.24)
    static let shakeKick = 330.0

    /// The strip: the highlight leading the finger, the row scrolling, the pick popping.
    static let highlight = Spring(response: 0.16, dampingRatio: 0.88)
    static let scroll = Spring(response: 0.3, dampingRatio: 1)
    static let pop = Spring(response: 0.3, dampingRatio: 0.5)
    static let popKick = 4.2
    /// A toast's symbol arriving.
    static let symbolPop = Spring(response: 0.34, dampingRatio: 0.55)
    static let symbolKick = 3.2
}
