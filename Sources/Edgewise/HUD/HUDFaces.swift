import CoreGraphics
import Foundation
import EdgewiseCore

// What each face of the island shows and how its parts move, as springs aimed at the latest update. Each face is a
// value driven by explicit times, so the snapshot can play it frame by frame exactly as the screen does.

/// In half points: whole pixels on a Retina panel, so an outline that has stopped moving stops changing.
func snappedHalf(_ value: CGFloat) -> CGFloat { (value * 2).rounded() / 2 }

// MARK: - Level

/// The level plate's state: the fill, the light, the pull past a wall and the boost.
struct LevelFace {
    private(set) var hud = LevelHUD(action: .volume, level: 0)
    /// Fill of the bar, 0...1.
    private(set) var level = SpringValue(0)
    /// 0 at rest (a finger resting on an edge), 1 lit (the level is changing).
    private(set) var lit = SpringValue(1)
    /// The pull past a wall, 0...1; dips below 0 while a released pull rings.
    private(set) var stretch = SpringValue(0)
    /// 0 in the normal range, 1 once the boost is through; overshoots on the snap.
    private(set) var boosted = SpringValue(0)
    /// Position inside the boost range.
    private(set) var boost = SpringValue(0)
    /// 1 the moment the boost breaks through, dying away after.
    private(set) var flash = SpringValue(0)
    private(set) var muted = SpringValue(0)
    /// 1 while a headphone limit applies.
    private(set) var capped = SpringValue(0)
    /// 1 while the boost asks for more than the panel can show now.
    private(set) var limited = SpringValue(0)
    /// The line above the bar, 0 closed and 1 open.
    private(set) var caption = SpringValue(0)
    /// Where the wall stands, as a level: the top of the range or a headphone limit inside it.
    private(set) var wall = 1.0
    /// What the line above the bar says; kept while it closes, so the words do not vanish before the room does.
    private(set) var captionText: (text: String, caution: Bool)?

    private var springs: [SpringValue] { [level, lit, stretch, boosted, boost, flash, muted, capped, limited, caption] }

    var isSettled: Bool { springs.allSatisfy(\.isSettled) }

    mutating func advance(to time: Double) {
        level.advance(to: time)
        lit.advance(to: time)
        stretch.advance(to: time)
        boosted.advance(to: time)
        boost.advance(to: time)
        flash.advance(to: time)
        muted.advance(to: time)
        capped.advance(to: time)
        limited.advance(to: time)
        caption.advance(to: time)
    }

    /// Aims at `next`. Not animated, everything is there at once: a plate coming up shows the level, it does not run
    /// up to it. `calm` is Reduce Motion: the same moves without overshoot.
    mutating func show(_ next: LevelHUD, animated: Bool, calm: Bool, at time: Double) {
        let fill = clamp01(next.level)
        let lit = next.phase == .adjusting ? 1.0 : 0
        let muted = next.muted ? 1.0 : 0
        // Once the boost is through, the pull is spent.
        let pull = next.boost == nil ? clamp01(next.stretch) : 0
        let capped = next.cap == nil ? 0.0 : 1
        let limited = LevelText.isLimited(next) ? 1.0 : 0
        if let note = next.note {
            captionText = (note, true)
        } else if let device = next.device {
            captionText = (device, false)
        }
        let caption = next.note != nil || next.device != nil ? 1.0 : 0
        // The mark stays where the wall last stood while a pull that was let go rings out.
        if let cap = next.cap { wall = clamp01(cap) } else if pull > 0 || !animated { wall = 1 }
        hud = next
        guard animated else {
            if caption == 0 { captionText = nil }
            self.level.set(fill, at: time)
            self.lit.set(lit, at: time)
            self.muted.set(muted, at: time)
            self.capped.set(capped, at: time)
            self.limited.set(limited, at: time)
            self.caption.set(caption, at: time)
            stretch.set(pull, at: time)
            boosted.set(next.boost == nil ? 0 : 1, at: time)
            boost.set(clamp01(next.boost ?? 0), at: time)
            flash.set(0, at: time)
            return
        }
        let settle = HUDSprings.settle
        let follow = HUDSprings.follow(next.action == .volume)
        self.level.aim(fill, follow, at: time)
        self.lit.aim(lit, calm ? settle : HUDSprings.wake, at: time)
        self.muted.aim(muted, settle, at: time)
        self.capped.aim(capped, settle, at: time)
        self.limited.aim(limited, limited > 0 ? HUDSprings.limit : settle, at: time)
        self.caption.aim(caption, calm ? settle : HUDSprings.yield, at: time)
        if let position = next.boost.map(clamp01) {
            if boosted.destination == 1 {
                // Inside the boost the plate follows the finger as the fill does. At the panel's ceiling it stops
                // opening: it can come back, not go on.
                if limited == 0 || position < boost.target { boost.aim(position, follow, at: time) }
            } else {
                // The break: the plate opens to where the boost starts, and flashes. A plate still closing from the
                // last boost moves there; a closed one is there at once.
                if boosted.value > 0.02 { boost.aim(position, follow, at: time) } else { boost.set(position, at: time) }
                boosted.aim(1, calm ? settle : HUDSprings.snap, at: time)
                if !calm {
                    flash.set(1, at: time)
                    flash.aim(0, HUDSprings.flash, at: time)
                }
            }
            stretch.aim(0, calm ? settle : HUDSprings.snap, at: time)
        } else {
            boosted.aim(0, settle, at: time)
            stretch.aim(pull, pull > 0 ? HUDSprings.pull : calm ? settle : HUDSprings.release, at: time)
        }
    }

    /// A pull nobody holds any more springs back.
    mutating func relax(calm: Bool, at time: Double) {
        guard hud.stretch > 0, hud.boost == nil else { return }
        hud.stretch = 0
        stretch.aim(0, calm ? HUDSprings.settle : HUDSprings.release, at: time)
    }

    /// The pull past the wall, eased like a band under tension: the first of it moves the most.
    private var eased: Double {
        let pull = stretch.value
        return pull >= 0 ? sin(min(pull, 1) * .pi / 2) : pull
    }

    /// Width the plate gains on the right; a little below zero while a released pull rings.
    var reach: CGFloat {
        let opened = boosted.value * (LevelLayout.boostOpen + LevelLayout.boostGrow * boost.value)
        return snappedHalf(min(max(LevelLayout.pullTravel * eased + opened, -6), LevelLayout.maxReach))
    }

    /// How much the plate thins, top and bottom, under a pull.
    var squeeze: CGFloat { snappedHalf(LevelLayout.pullSqueeze * clamp01(eased)) }

    /// The plate's height before a pull thins it: taller while the caption line is open.
    var height: CGFloat {
        snappedHalf(LevelLayout.height + (LevelLayout.captionHeight - LevelLayout.height) * caption.value)
    }

    var radius: CGFloat {
        LevelLayout.radius + (LevelLayout.captionRadius - LevelLayout.radius) * caption.value
    }

    /// Dropped while the caption line is closing, once nothing of it shows.
    mutating func tidy() {
        if caption.isSettled, caption.value == 0, hud.note == nil, hud.device == nil { captionText = nil }
    }
}

/// The level's value in digits, held to what the display can show.
enum LevelText {
    /// The panel's ceiling in the steps nits are shown in (fifties above 100, tens below), rounded down: never more
    /// than the panel can do.
    static func ceiling(_ hud: LevelHUD) -> Double? {
        guard hud.boost != nil, let ceiling = hud.ceiling else { return nil }
        let step = ceiling > 100 ? 50.0 : 10
        return (ceiling / step).rounded(.down) * step
    }

    /// True while the boost asks for more than the panel can show right now.
    static func isLimited(_ hud: LevelHUD) -> Bool {
        guard let limit = ceiling(hud), let nits = hud.nits else { return false }
        return nits >= limit
    }

    /// The number and its unit. Volume is a whole number out of 100. Brightness is nits; a percentage only when the
    /// panel's luminance is not known.
    static func value(_ hud: LevelHUD) -> (number: String, unit: String?) {
        if hud.action == .brightness, let nits = hud.nits {
            let shown = ceiling(hud).map { min(nits, $0) } ?? nits
            return ("\(Int(shown.rounded()))", "nits")
        }
        let percent = Int((clamp01(hud.level) * 100).rounded())
        return ("\(percent)", hud.action == .brightness ? "%" : nil)
    }

    /// Said in place of the bar when the output cannot be changed.
    static func unavailable(_ hud: LevelHUD) -> String {
        hud.action == .brightness ? "No built-in display" : "Output volume is fixed"
    }
}

// MARK: - Card

/// One song on the card, with the way its cover and its words come and go.
struct CardSong {
    private(set) var item: NowPlaying
    private(set) var artwork: HUDArtwork?
    /// The light the song's colour glows in: the cover's, else the playing app's, else a quiet white.
    private(set) var accent: HUDColor
    /// Where the song was, and when, so the progress runs on from there while it plays.
    private(set) var anchorTime: Double
    private(set) var anchorPosition: Double?

    /// The cover and the words: `in` runs 0 → 1 as each comes in from `from` (a side: -1 left, 1 right), then `out`
    /// 0 → 1 as each goes toward `to`. Coming in on their own the words rise `rise` points into place; going on
    /// their own they lift `lift` points.
    var coverIn = SpringValue(1)
    var coverOut = SpringValue(0)
    var wordsIn = SpringValue(1)
    var wordsOut = SpringValue(0)
    var from: CGFloat = 0
    var to: CGFloat = 0
    var rise: CGFloat = 0
    var lift: CGFloat = 0
    /// A cover that came late, over its placeholder.
    var artReveal = SpringValue(1)

    init(_ item: NowPlaying, target: Double?, artwork: HUDArtwork?, iconColour: HUDColor?, at time: Double, date: Date) {
        self.item = item
        self.artwork = artwork
        accent = (artwork?.accent ?? iconColour)?.asLight ?? HUDColor(red: 0.86, green: 0.86, blue: 0.88)
        anchorTime = time
        anchorPosition = target ?? item.position(at: date)
    }

    var isLeaving: Bool { coverOut.destination > 0 }

    var isGone: Bool {
        coverOut.isSettled && coverOut.value >= 1 && wordsOut.isSettled && wordsOut.value >= 1
    }

    var isSettled: Bool {
        coverIn.isSettled && coverOut.isSettled && wordsIn.isSettled && wordsOut.isSettled && artReveal.isSettled
    }

    var isPlaying: Bool { item.rate > 0 }

    /// Seconds into the song at `time`, running on while it plays; nil when unknown.
    func position(at time: Double) -> Double? {
        guard let start = anchorPosition else { return nil }
        let value = start + item.rate * max(0, time - anchorTime)
        return min(max(value, 0), item.duration ?? .infinity)
    }

    mutating func advance(to time: Double) {
        coverIn.advance(to: time)
        coverOut.advance(to: time)
        wordsIn.advance(to: time)
        wordsOut.advance(to: time)
        artReveal.advance(to: time)
    }

    /// A newer report of the same song: a seek, a pause, its cover arriving.
    mutating func update(_ next: NowPlaying, target: Double?, artwork: HUDArtwork?, iconColour: HUDColor?, calm: Bool,
        at time: Double, date: Date)
    {
        if next.artworkID != item.artworkID || (self.artwork == nil) != (artwork == nil) {
            let arriving = self.artwork == nil && artwork != nil
            self.artwork = artwork
            accent = (artwork?.accent ?? iconColour)?.asLight ?? accent
            if arriving {
                artReveal.set(0, at: time)
                artReveal.aim(1, calm ? HUDSprings.settle : HUDSprings.cover, at: time)
            }
        }
        item = next
        anchorTime = time
        anchorPosition = target ?? next.position(at: date)
    }
}

/// The song card: the songs on it, and what belongs to the card itself and never travels (the skip chip, the
/// play and pause sign, the failure line, the progress line).
struct CardFace {
    /// Oldest first; the song on show is the last.
    private(set) var songs: [CardSong] = []
    private(set) var reason = MediaHUD.Reason.changed
    /// The skip chip's running total, and its springs: in and out, and the bounce of each tap.
    private(set) var chipTotal: Double?
    private(set) var chip = SpringValue(0)
    private(set) var chipPulse = SpringValue(0)
    /// The sign over the cover: 0 a play triangle, 1 pause bars; and how much of it shows, and the dim under it.
    private(set) var sign = SpringValue(0)
    private(set) var signShown = SpringValue(0)
    private(set) var dim = SpringValue(0)
    /// A command that did not go through: the line saying why, and the card shaking its head.
    private(set) var failure: String?
    private(set) var failureShown = SpringValue(0)
    private(set) var shake = SpringValue(0, precision: 0.02)
    /// Seconds between where the progress line is drawn and where the song is: a skip glides the line there.
    private(set) var seekOffset = SpringValue(0, precision: 0.01)

    var current: CardSong? { songs.last }

    private var cardSprings: [SpringValue] { [chip, chipPulse, sign, signShown, dim, failureShown, shake, seekOffset] }

    var isSettled: Bool { cardSprings.allSatisfy(\.isSettled) && songs.allSatisfy(\.isSettled) }

    mutating func advance(to time: Double) {
        chip.advance(to: time)
        chipPulse.advance(to: time)
        sign.advance(to: time)
        signShown.advance(to: time)
        dim.advance(to: time)
        failureShown.advance(to: time)
        shake.advance(to: time)
        seekOffset.advance(to: time)
        for index in songs.indices { songs[index].advance(to: time) }
        // A song that has dissolved away is dropped; the one on show always stays.
        if songs.count > 1 { songs.removeAll { $0.isGone && $0.isLeaving } }
        if songs.count > CardLayout.depth { songs.removeFirst(songs.count - CardLayout.depth) }
        if failureShown.isSettled, failureShown.value == 0 { failure = nil }
        if chip.isSettled, chip.value == 0 { chipTotal = nil }
    }

    /// Where the progress line is drawn at `time`.
    func shownPosition(at time: Double) -> Double? {
        guard let song = current, let position = song.position(at: time) else { return nil }
        return min(max(position + seekOffset.value, 0), song.item.duration ?? .infinity)
    }

    /// A card coming up on its own: the glass is already on its way; the cover comes into focus `lead` +
    /// `coverLead` after it and the words rise into place `lead` + `wordsLead` after it. Under Reduce Motion they all
    /// come together.
    mutating func arrive(_ media: MediaHUD, artwork: HUDArtwork?, iconColour: HUDColor?, lead: Double, calm: Bool,
        at time: Double, date: Date)
    {
        guard let item = media.item else { return }
        var song = CardSong(item, target: media.targetPosition, artwork: artwork, iconColour: iconColour, at: time,
            date: date)
        song.coverIn.set(0, at: time)
        song.wordsIn.set(0, at: time)
        if calm {
            song.coverIn.aim(1, HUDSprings.enter, at: time)
            song.wordsIn.aim(1, HUDSprings.enter, at: time)
        } else {
            song.rise = CardLayout.rise
            song.coverIn.aim(1, HUDSprings.arriveCover, at: time, after: lead + HUDTiming.coverLead)
            song.wordsIn.aim(1, HUDSprings.arriveWords, at: time, after: lead + HUDTiming.wordsLead)
        }
        songs = [song]
        seekOffset.set(0, at: time)
        chip.set(0, at: time)
        chipPulse.set(0, at: time)
        failureShown.set(0, at: time)
        signShown.set(0, at: time)
        dim.set(0, at: time)
        shake.set(0, at: time)
        applyReason(media, calm: calm, at: time, fresh: true)
    }

    /// The same card again, for a card that waited and is now shown for the first time.
    mutating func restage(lead: Double, calm: Bool, at time: Double) {
        guard var song = songs.last else { return }
        song.coverIn.set(0, at: time)
        song.wordsIn.set(0, at: time)
        song.coverOut.set(0, at: time)
        song.wordsOut.set(0, at: time)
        song.from = 0
        if calm {
            song.coverIn.aim(1, HUDSprings.enter, at: time)
            song.wordsIn.aim(1, HUDSprings.enter, at: time)
        } else {
            song.rise = CardLayout.rise
            song.coverIn.aim(1, HUDSprings.arriveCover, at: time, after: lead + HUDTiming.coverLead)
            song.wordsIn.aim(1, HUDSprings.arriveWords, at: time, after: lead + HUDTiming.wordsLead)
        }
        songs = [song]
    }

    /// An update while the card is on show (or on its way out, which it then turns back from). The same song
    /// changes in place; another one takes its place, its cover and words following the finger.
    mutating func receive(_ media: MediaHUD, artwork: HUDArtwork?, iconColour: HUDColor?, calm: Bool, at time: Double,
        date: Date)
    {
        guard let item = media.item else { return }
        if let index = songs.indices.last, songs[index].item.isSameItem(as: item) {
            let before = shownPosition(at: time)
            songs[index].update(item, target: media.targetPosition, artwork: artwork, iconColour: iconColour,
                calm: calm, at: time, date: date)
            // The line never jumps: it glides from where it was drawn to where the song now is.
            if let before, let now = songs[index].position(at: time), !calm {
                seekOffset.set(before - now, at: time)
                seekOffset.aim(0, HUDSprings.seek, at: time)
            } else {
                seekOffset.set(0, at: time)
            }
            // A card on its way out comes back.
            if songs[index].isLeaving {
                songs[index].coverOut.aim(0, HUDSprings.swap, at: time)
                songs[index].wordsOut.aim(0, HUDSprings.swap, at: time)
            }
            applyReason(media, calm: calm, at: time, fresh: false)
            return
        }
        // Another song. A flick to the right (the next song, or one that changed by itself) carries the old cover
        // and words out to the right and brings the new ones in from the left. The old words go at once and
        // quickly, the new ones follow a beat later, so two titles never stand readable on top of each other.
        let side: CGFloat =
            calm ? 0 : media.side.map { CGFloat($0 < 0 ? -1 : 1) } ?? (media.reason == .previous ? -1 : 1)
        let spring = calm ? HUDSprings.settle : HUDSprings.swap
        let lag = calm ? 0 : HUDTiming.swapLag
        for index in songs.indices where !songs[index].isLeaving {
            songs[index].coverIn.freeze(at: time)
            songs[index].wordsIn.freeze(at: time)
            songs[index].to = side
            songs[index].lift = 0
            songs[index].coverOut.aim(1, spring, at: time)
            songs[index].wordsOut.aim(1, calm ? spring : HUDSprings.depart, at: time)
        }
        var song = CardSong(item, target: media.targetPosition, artwork: artwork, iconColour: iconColour, at: time,
            date: date)
        song.from = -side
        song.coverIn.set(0, at: time)
        song.wordsIn.set(0, at: time)
        song.coverIn.aim(1, spring, at: time)
        song.wordsIn.aim(1, spring, at: time, after: lag)
        songs.append(song)
        seekOffset.set(0, at: time)
        applyReason(media, calm: calm, at: time, fresh: false)
    }

    /// Replaces what the card holds without showing it: a card that arrived during a slide and waits for it.
    mutating func hold(_ media: MediaHUD, artwork: HUDArtwork?, iconColour: HUDColor?, calm: Bool, at time: Double,
        date: Date)
    {
        guard let item = media.item else { return }
        if let index = songs.indices.last, songs[index].item.isSameItem(as: item) {
            songs[index].update(item, target: media.targetPosition, artwork: artwork, iconColour: iconColour,
                calm: true, at: time, date: date)
        } else {
            songs = [CardSong(item, target: media.targetPosition, artwork: artwork, iconColour: iconColour, at: time,
                date: date)]
        }
        seekOffset.set(0, at: time)
        applyReason(media, calm: true, at: time, fresh: true)
    }

    /// The card going on its own: the words lift and dissolve, then the cover. Under Reduce Motion together.
    mutating func depart(calm: Bool, at time: Double) {
        guard let index = songs.indices.last else { return }
        songs[index].coverIn.freeze(at: time)
        songs[index].wordsIn.freeze(at: time)
        songs[index].to = 0
        songs[index].lift = calm ? 0 : CardLayout.lift
        let spring = calm ? HUDSprings.leave : HUDSprings.depart
        songs[index].wordsOut.aim(1, spring, at: time)
        songs[index].coverOut.aim(1, spring, at: time, after: calm ? 0 : HUDTiming.coverAfterWords)
    }

    /// The resumed sign has been seen: it dissolves and the cover lights up.
    mutating func settleSign(calm: Bool, at time: Double) {
        guard current?.isPlaying ?? false else { return }
        signShown.aim(0, HUDSprings.settle, at: time)
        dim.aim(0, HUDSprings.settle, at: time)
    }

    mutating func clear() {
        songs = []
        chipTotal = nil
        failure = nil
    }

    /// What the reason says beyond the song: a skip shows its chip, a pause its sign, a failure its line.
    private mutating func applyReason(_ media: MediaHUD, calm: Bool, at time: Double, fresh: Bool) {
        reason = media.reason
        let playing = media.item?.rate ?? 0 > 0
        let toggle = calm ? HUDSprings.settle : HUDSprings.sign
        if case .skipped(let total) = media.reason {
            chipTotal = total
            if fresh { chip.set(1, at: time) } else { chip.aim(1, calm ? HUDSprings.settle : HUDSprings.chip, at: time) }
            if !calm { chipPulse.kick(HUDSprings.chipKick, HUDSprings.chipPulse, at: time) }
        } else {
            chip.aim(0, HUDSprings.settle, at: time)
        }
        if case .failed(let message) = media.reason {
            failure = message
            failureShown.aim(1, HUDSprings.settle, at: time)
            if !calm { shake.kick(HUDSprings.shakeKick, HUDSprings.shake, at: time) }
        } else {
            failureShown.aim(0, HUDSprings.settle, at: time)
        }
        switch media.reason {
        case .paused:
            // The triangle folds into the bars over a cover that dims.
            if signShown.value < 0.05 { sign.set(0, at: time) }
            sign.aim(1, toggle, at: time)
            signShown.aim(1, toggle, at: time)
            dim.aim(1, HUDSprings.settle, at: time)
        case .resumed:
            if signShown.value < 0.05 { sign.set(1, at: time) }
            sign.aim(0, toggle, at: time)
            signShown.aim(1, toggle, at: time)
            dim.aim(0.45, HUDSprings.settle, at: time)
        default:
            // Paused, whatever brought the card: the bars stay over the dimmed cover.
            sign.aim(playing ? 0 : 1, toggle, at: time)
            signShown.aim(playing ? 0 : 1, HUDSprings.settle, at: time)
            dim.aim(playing ? 0 : 1, HUDSprings.settle, at: time)
        }
        if fresh {
            // A card coming up shows the state as it is; only a card already on show moves between states.
            sign.set(sign.destination, at: time)
            signShown.set(signShown.destination, at: time)
            dim.set(dim.destination, at: time)
            failureShown.set(failureShown.destination, at: time)
            // A card that comes up for a resume shows the bars turning into the triangle.
            if case .resumed = media.reason, !calm {
                sign.set(1, at: time)
                sign.aim(0, toggle, at: time, after: HUDTiming.wordsLead)
            }
        }
    }
}

// MARK: - Scrub

/// The strip of apps (or tabs) and the highlight leading the finger.
struct ScrubFace {
    private(set) var hud = ScrubHUD(items: [], selected: 0, lead: 0, phase: .armed)
    /// The highlight's place, in items; between two while the finger leads it.
    private(set) var highlight = SpringValue(0, precision: 0.0005)
    /// The first item in view, fractional while the row scrolls.
    private(set) var scroll = SpringValue(0, precision: 0.0005)
    /// The pick popping as the finger lifts; the ready glow as the strip arms; the strip dimming on a cancel.
    private(set) var pop = SpringValue(0)
    private(set) var ready = SpringValue(0)
    private(set) var dim = SpringValue(0)

    var isSettled: Bool { [highlight, scroll, pop, ready, dim].allSatisfy(\.isSettled) }

    var visible: Int { min(max(hud.items.count, 1), ScrubLayout.maxVisible) }

    var isActive: Bool { hud.phase == .armed || hud.phase == .scrubbing }

    mutating func advance(to time: Double) {
        highlight.advance(to: time)
        scroll.advance(to: time)
        pop.advance(to: time)
        ready.advance(to: time)
        dim.advance(to: time)
    }

    mutating func show(_ next: ScrubHUD, fresh: Bool, calm: Bool, at time: Double) {
        let count = next.items.count
        let selected = min(max(next.selected, 0), max(count - 1, 0))
        var shown = next
        shown.selected = selected
        let lean = count > 1 ? min(max(next.lead, -1), 1) * ScrubLayout.leadShare : 0
        let place = min(max(Double(selected) + lean, 0), Double(max(count - 1, 0)))
        let first = Self.firstInView(selected: selected, count: count)
        let follow = calm ? Spring(response: HUDSprings.highlight.response, dampingRatio: 1) : HUDSprings.highlight
        if fresh {
            highlight.set(place, at: time)
            scroll.set(first, at: time)
            pop.set(0, at: time)
            dim.set(0, at: time)
            if !calm {
                ready.set(1, at: time)
                ready.aim(0, Spring(response: 0.7, dampingRatio: 1), at: time)
            }
        } else {
            highlight.aim(place, follow, at: time)
            scroll.aim(first, HUDSprings.scroll, at: time)
        }
        switch next.phase {
        case .committed:
            highlight.aim(Double(selected), follow, at: time)
            if !calm, hud.phase != .committed { pop.kick(HUDSprings.popKick, HUDSprings.pop, at: time) }
        case .cancelled:
            dim.aim(1, HUDSprings.fadeOut, at: time)
        case .armed, .scrubbing:
            dim.aim(0, HUDSprings.settle, at: time)
        }
        hud = shown
    }

    /// The finger left without a pick.
    mutating func cancel(at time: Double) {
        hud.phase = .cancelled
        dim.aim(1, HUDSprings.fadeOut, at: time)
    }

    /// The selection stays in the middle of the row where there are more items than room.
    private static func firstInView(selected: Int, count: Int) -> Double {
        let visible = min(count, ScrubLayout.maxVisible)
        guard count > visible else { return 0 }
        return Double(min(max(selected - (visible - 1) / 2, 0), count - visible))
    }
}

// MARK: - Toast

struct ToastFace {
    private(set) var toast = ActionToast(symbol: "checkmark", title: "")
    /// Drawn in the caution colour: a media command that found nothing to act on.
    private(set) var caution = false
    private(set) var symbolPop = SpringValue(0)

    var isSettled: Bool { symbolPop.isSettled }

    mutating func advance(to time: Double) {
        symbolPop.advance(to: time)
    }

    mutating func show(_ next: ActionToast, caution: Bool, calm: Bool, at time: Double) {
        let changed = next != toast
        toast = next
        self.caution = caution
        if changed, !calm { symbolPop.kick(HUDSprings.symbolKick, HUDSprings.symbolPop, at: time) }
    }
}
