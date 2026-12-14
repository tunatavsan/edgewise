import AppKit
import ImageIO
import SwiftUI

/// The song card: the level HUD's island grown to hold what is playing. The cover on the left with its colour
/// glowing out across the glass, then the title, the artist and the album, and along the bottom a line of the
/// song's progress between the time gone and the time left, running while the song plays.
///
/// It is the same plate as the level, in the same place: the island changes shape between the two and never
/// shows both. When the song changes while the card is up, the card itself stays perfectly still: only the cover
/// and the words change. They follow the finger: a flick to the right (the next song, or a change Kenar did not
/// make) carries the last song's cover and words out to the right, dissolving, while the new ones come in from the
/// left out of a blur; a flick to the left the other way. The meter, the progress line and the cover's glow stay
/// where they are and change in place. A pause folds the little meter beside the title away and lays a pause sign
/// over the cover; nothing moves for it.
enum CardMetrics {
    /// The plate as a card. Its bottom edge is the level plate's, so the island grows up and out from there.
    static let size = CGSize(width: 368, height: 98)
    static let cornerRadius: CGFloat = 22
    static let inset: CGFloat = 13
    static let cover: CGFloat = 72
    /// Concentric with the plate's corner.
    static var coverRadius: CGFloat { cornerRadius - inset }
    static let textGap: CGFloat = 14
    static let trailing: CGFloat = 16
    /// A line too long for its room fades out over this much at its end; it is never cut mid-letter or scrolled.
    static let fade: CGFloat = 26
    /// The meter beside the title: three bars, at rest heights out of `meterHeight`.
    static let meterBars: [CGFloat] = [0.55, 1, 0.72]
    static let meterHeight: CGFloat = 11
    static let meterBar: CGFloat = 2.5
    static let meterGap: CGFloat = 2
    /// The progress line and its gaps to the times either side.
    static let progressBar: CGFloat = 3
    static let progressGap: CGFloat = 8

    /// The blur the card comes out of while the island turns into it.
    static let blur: CGFloat = 6
    /// A change of song: how far the cover and the words travel, the blur they dissolve into and come out of, and
    /// how far the words trail the cover.
    static let travel: CGFloat = 22
    static let swapBlur: CGFloat = 10
    static let lag = 0.035
    /// A card coming up on its own (the song changed while nothing was on show): the plate comes first, the cover
    /// comes into focus `coverLead` after it, and the words rise `rise` points into place `wordsLead` after it.
    static let coverLead = 0.03
    static let wordsLead = 0.06
    static let rise: CGFloat = 7
    /// The card going: its words drift `lift` points up and dissolve, the cover after them, and the plate
    /// dissolves `plateAfter` later, so it is never seen leaving with half its content.
    static let lift: CGFloat = -5
    static let plateAfter = 0.12
    /// Songs on the deck at most: the one on show and two still dissolving, for flicks faster than a change.
    static let depth = 3
    /// The cover's own colour, as light over the glass around it.
    static let glow = 0.42
    static let glowRadius: CGFloat = 150

    // Timing.
    /// Seconds a card stays when the song changed: the one number to tune. A pause or a resume says less and
    /// stays for `brief` of it.
    static let hold = 3.5
    static let brief = 0.6
    /// A cover that comes in late is on show at least this long.
    static let coverHold = 1.6
    /// A card a slide interrupted comes back after it only if this much of its time is left, and only while it is
    /// this fresh.
    static let returnAtLeast = 0.8
    static let staleAfter = 12.0
    /// The progress line and the times move this often while nothing else does: once a second, as the times change,
    /// is smooth enough for a line that crosses its length in minutes, and the frame clock sleeps in between.
    static let tick = 1.0

    static func hold(for reason: TrackCard.Reason) -> Double {
        switch reason {
        case .paused, .resumed: hold * brief
        case .changed, .next, .previous: hold
        }
    }
}

enum CardSprings {
    /// The island between level and card: the size settles with a slight overshoot, like a live activity.
    static let morph = Spring(response: 0.46, dampingRatio: 0.8)
    /// The card giving the island to a slide: quicker and without overshoot, since the level answers a finger.
    static let yield = Spring(response: 0.3, dampingRatio: 0.9)
    /// One song's cover and words going out and the next one's coming in: critically damped, so they glide to rest
    /// and never wobble about it.
    static let swap = Spring(response: 0.4, dampingRatio: 1)
    /// The cover and the words of a card coming up on its own: the words settle with a hint of give, like a live
    /// activity; the cover does not move, so it needs none.
    static let arriveWords = Spring(response: 0.42, dampingRatio: 0.82)
    static let arriveCover = Spring(response: 0.38, dampingRatio: 1)
    /// The words and the cover going before the plate.
    static let depart = Spring(response: 0.26, dampingRatio: 1)
    /// A cover arriving over its placeholder: quick, since it is already late.
    static let cover = Spring(response: 0.24, dampingRatio: 1)
    /// The meter rising for play and folding away for a pause; it bounces once.
    static let playing = Spring(response: 0.34, dampingRatio: 0.72)
}

// MARK: - Model

/// A card ready to draw: its cover decoded once, its colour made fit to glow, and the moment its song was at the
/// position the card carries.
struct CardFace {
    private(set) var card: TrackCard
    private(set) var cover: CGImage?
    private(set) var tone: HUDTone?
    /// The media time at which the song was at `card.position`.
    private var anchor: TimeInterval

    init(_ card: TrackCard, time: TimeInterval, age: TimeInterval) {
        self.card = card
        anchor = time - age
        cover = card.artwork.flatMap(Self.decode)
        tone = card.accent.map(HUDTone.glow)
    }

    /// The same song again: a newer state of it, or its cover arriving. A cover already decoded is kept.
    mutating func update(_ next: TrackCard, time: TimeInterval, age: TimeInterval) {
        if next.artwork != card.artwork { cover = next.artwork.flatMap(Self.decode) }
        if next.accent != card.accent { tone = next.accent.map(HUDTone.glow) }
        // A cover arriving carries the card it came with; only a newer report moves the position.
        if next.stamp != card.stamp { anchor = time - age }
        card = next
    }

    /// Seconds into the song at `time`: running on from the card's position while it plays.
    func elapsed(at time: TimeInterval) -> Double? {
        guard let start = card.position else { return nil }
        let value = start + (card.playing ? max(0, time - anchor) : 0)
        return min(max(value, 0), card.duration ?? .infinity)
    }

    private static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(
            source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}

/// The songs on the card and how they move. The song on show is the last one; a song a newer one replaced stays on
/// the deck until it has dissolved away. Only a song's cover and its words move, each on its own passage; what
/// belongs to the card (the plate, the meter, the progress line, the glow) stays where it is and changes in place.
struct CardDeck {
    /// The way of a song's cover or of its words at one instant: `enter` runs 0 → 1 as it comes in from the side
    /// `from`, then `leave` 0 → 1 as it goes out towards `to`. A side is -1 left, 1 right, 0 where it stands.
    struct Passage {
        var enter = 1.0
        var leave = 0.0
        var from: CGFloat = 0
        var to: CGFloat = 0
        /// Points below its place it comes in from, and points below (negative: above) it goes out to.
        var rise: CGFloat = 0
        var lift: CGFloat = 0
    }

    struct Song {
        var face: CardFace
        /// The cover over its placeholder, 0...1, and the song playing (1) or paused (0) under the pause sign.
        var cover: Double
        var playing: Double
        var art: Passage
        var text: Passage
    }

    struct Frame {
        /// Oldest first; the song on show is the last.
        var songs: [Song] = []
        /// The meter beside the title, 1 playing and 0 paused. It is the card's, not a song's, so it never travels.
        var meter = 1.0
        var time: TimeInterval = 0
    }

    /// A passage as springs.
    private struct Glide {
        var enter = SpringValue(1)
        var leave = SpringValue()
        var from: CGFloat = 0
        var to: CGFloat = 0
        var rise: CGFloat = 0
        var lift: CGFloat = 0

        var isLeaving: Bool { leave.target > 0 }

        func at(_ time: TimeInterval) -> Passage {
            Passage(
                enter: enter.value(at: time), leave: leave.value(at: time), from: from, to: to, rise: rise, lift: lift)
        }

        func isSettled(at time: TimeInterval) -> Bool {
            enter.isSettled(at: time) && leave.isSettled(at: time)
        }

        func isGone(at time: TimeInterval) -> Bool {
            isLeaving && leave.isSettled(at: time)
        }

        /// In from `side`, starting `lag` after `time`.
        mutating func arrive(
            from side: CGFloat, rise: CGFloat = 0, with spring: Spring, time: TimeInterval, lag: TimeInterval
        ) {
            from = side
            self.rise = rise
            enter.set(0)
            enter.aim(at: 1, with: spring, time: time + lag)
        }

        /// Out towards `side`, starting `lag` after `time`, from wherever it is: a way in still under way stops
        /// where it has got to, so nothing jumps and nothing turns back into view.
        mutating func depart(
            towards side: CGFloat, lift: CGFloat = 0, with spring: Spring, time: TimeInterval, lag: TimeInterval
        ) {
            to = side
            self.lift = lift
            enter.set(enter.value(at: time))
            leave.aim(at: 1, with: spring, time: time + lag)
        }
    }

    /// A song as springs.
    private struct Entry {
        var face: CardFace
        var cover = SpringValue()
        var playing = SpringValue(1)
        var art = Glide()
        var text = Glide()

        func isGone(at time: TimeInterval) -> Bool { art.isGone(at: time) && text.isGone(at: time) }

        func isSettled(at time: TimeInterval) -> Bool {
            cover.isSettled(at: time) && playing.isSettled(at: time) && art.isSettled(at: time)
                && text.isSettled(at: time)
        }
    }

    private var songs: [Entry] = []
    private var meter = SpringValue(1)

    func frame(at time: TimeInterval) -> Frame {
        Frame(
            songs: songs.filter { !$0.isGone(at: time) }.map {
                Song(
                    face: $0.face, cover: $0.cover.value(at: time), playing: $0.playing.value(at: time),
                    art: $0.art.at(time), text: $0.text.at(time))
            },
            meter: meter.value(at: time), time: time)
    }

    func isSettled(at time: TimeInterval) -> Bool {
        meter.isSettled(at: time) && songs.allSatisfy { $0.isSettled(at: time) }
    }

    /// The card is going: the words drift up and dissolve, then the cover, before the plate itself goes.
    mutating func fade(time: TimeInterval) {
        guard let index = songs.indices.last, !songs[index].art.isLeaving else { return }
        songs[index].cover.set(songs[index].cover.value(at: time))
        songs[index].playing.set(songs[index].playing.value(at: time))
        songs[index].text.depart(towards: 0, lift: CardMetrics.lift, with: CardSprings.depart, time: time, lag: 0)
        songs[index].art.depart(towards: 0, with: CardSprings.depart, time: time, lag: CardMetrics.lag)
    }

    /// Puts a card on the deck. `replacing` is true while a card is on show: another song then takes its place,
    /// and the one on show goes. `age` is how long ago the card's report was made.
    mutating func receive(
        _ card: TrackCard, replacing: Bool, calm: Bool, time: TimeInterval, age: TimeInterval
    ) {
        let settle = HUDSprings.settle
        let state = card.playing ? 1.0 : 0
        let toggle = calm ? settle : CardSprings.playing
        songs.removeAll { $0.isGone(at: time) }
        if var shown = songs.last, !shown.art.isLeaving, shown.face.card.id == card.id,
            replacing || shown.face.card.stamp == card.stamp
        {
            // The song on show, or the card a slide interrupted coming back: a cover arriving, a pause, a resume.
            // It changes where it is.
            let arriving = shown.face.cover == nil && card.artwork != nil
            shown.face.update(card, time: time, age: age)
            if arriving, shown.face.cover != nil {
                shown.cover.aim(at: 1, with: calm ? settle : CardSprings.cover, time: time)
            }
            shown.playing.aim(at: state, with: toggle, time: time)
            songs[songs.count - 1] = shown
            meter.aim(at: state, with: toggle, time: time)
            return
        }
        var next = Entry(face: CardFace(card, time: time, age: age))
        next.cover.set(next.face.cover == nil ? 0 : 1)
        guard replacing, !songs.isEmpty else {
            // A card on its own: the plate brings it in, and nothing in it travels. A pause folds the meter down in
            // view and a resume raises it; any other card shows the state as it is.
            switch card.reason {
            case .paused, .resumed:
                next.playing.set(1 - state)
                next.playing.aim(at: state, with: toggle, time: time)
                meter.set(1 - state)
                meter.aim(at: state, with: toggle, time: time)
            case .changed, .next, .previous:
                next.playing.set(state)
                meter.set(state)
                // Another song, with nothing on show: the plate comes up, then the cover comes into focus and the
                // words rise into place under it.
                if !calm {
                    next.art.arrive(from: 0, with: CardSprings.arriveCover, time: time, lag: CardMetrics.coverLead)
                    next.text.arrive(
                        from: 0, rise: CardMetrics.rise, with: CardSprings.arriveWords, time: time,
                        lag: CardMetrics.wordsLead)
                }
            }
            songs = [next]
            return
        }
        // Another song while one is on show. Its cover and words follow the finger: a flick to the right (the next
        // song, or one Kenar did not change) carries the old ones out to the right and brings the new ones in from
        // the left. A pause or resume that comes with another song only dissolves in place.
        let side: CGFloat =
            switch card.reason {
            case .previous: card.side.map { CGFloat($0) } ?? -1
            case .next: card.side.map { CGFloat($0) } ?? 1
            case .changed: 1
            case .paused, .resumed: 0
            }
        let spring = calm ? settle : CardSprings.swap
        let lag = calm ? 0 : CardMetrics.lag
        for index in songs.indices where !songs[index].art.isLeaving {
            // What it shows stops changing as it goes.
            songs[index].cover.set(songs[index].cover.value(at: time))
            songs[index].playing.set(songs[index].playing.value(at: time))
            songs[index].art.depart(towards: side, with: spring, time: time, lag: 0)
            songs[index].text.depart(towards: side, with: spring, time: time, lag: lag)
        }
        next.playing.set(state)
        next.art.arrive(from: -side, with: spring, time: time, lag: 0)
        next.text.arrive(from: -side, with: spring, time: time, lag: lag)
        songs.append(next)
        if songs.count > CardMetrics.depth { songs.removeFirst(songs.count - CardMetrics.depth) }
        meter.aim(at: state, with: toggle, time: time)
    }
}

// MARK: - Drawing

/// Draws the card into its box: the cover's glow first, then each song's cover and words where their passages have
/// got to, and over them what belongs to the card and never travels: the meter, the progress line and the times.
/// The caller has clipped the context to the island's outline, so a card still opening is cut by the plate's edge.
struct SongCardPainter {
    var deck: CardDeck.Frame
    /// How far the island has become the card, 0...1: the card fades and comes into focus with it.
    var share: Double
    /// The blur the whole HUD is coming in or going out of.
    var haze: CGFloat
    /// Reduce Motion: nothing travels and nothing blurs; one song fades into the next.
    var calm: Bool
    /// Increase Contrast: the quieter lines (artist, album, times) are drawn nearly as bright as the title.
    var sharp = false

    /// Where a song's cover or words are drawn at one instant, and how clearly.
    private struct Pose {
        var offset: CGFloat = 0
        var drop: CGFloat = 0
        var opacity = 1.0
        var blur: CGFloat = 0
    }

    func draw(in context: inout GraphicsContext, box: CGRect) {
        guard share > 0.01, !deck.songs.isEmpty else { return }
        let reveal = calm ? 1 : ramp(share, 0, 1)
        let haze = max(haze, calm ? 0 : CardMetrics.blur * CGFloat(1 - reveal))
        let art = CGRect(
            x: box.minX + CardMetrics.inset, y: box.minY + CardMetrics.inset, width: CardMetrics.cover,
            height: CardMetrics.cover)
        let songs = deck.songs

        // One song's colour turns into the next one's across the glass, and never dims between the two.
        for (song, weight) in zip(songs, weights(songs.map(\.art))) {
            paintGlow(song.face.tone, cover: song.cover, share: share * weight, in: &context, box: box)
        }
        for song in songs {
            draw(pose(song.art, share: share), haze: haze, in: &context) {
                paintCover(song.face, share: song.cover, playing: song.playing, in: &$0, rect: art)
            }
            draw(pose(song.text, share: share), haze: haze, in: &context) {
                paintWords(song.face, in: &$0, art: art, box: box)
            }
        }
        // The meter stands at the title's baseline, the same for every song that has a progress line.
        let row = weights(songs.map(\.text))
        let baseline = zip(songs, row).reduce(CGFloat(0)) { sum, pair in
            sum + CGFloat(pair.1) * words(pair.0.face, in: context, art: art).baseline
        }
        // What belongs to the card comes and goes with the words of a card coming up or going on its own, so the
        // progress line and the meter never show ahead of the title or linger after it.
        let along: Double = {
            guard !calm, songs.count == 1, let way = songs.last?.text else { return 1 }
            var share = 1.0
            if way.rise != 0 { share *= ramp(min(max(way.enter, 0), 1), 0.08, 0.6) }
            if way.lift != 0 { share *= 1 - ramp(min(max(way.leave, 0), 1), 0, 0.6) }
            return share
        }()
        draw(Pose(opacity: share * along), haze: haze, in: &context) { still in
            paintMeter(playing: deck.meter, in: &still, right: box.maxX - CardMetrics.trailing, baseline: baseline)
            paintProgress(
                songs, weights: row, in: &still, from: art.maxX + CardMetrics.textGap,
                to: box.maxX - CardMetrics.trailing, y: art.maxY - 5.5)
        }
    }

    /// A passage as a pose. Coming in, the song is faint and out of focus at first, `travel` away on the side it
    /// comes from, and is in focus well before it has quite come to rest. Going out, it dissolves within the first
    /// part of the way, so only the start of its travel is seen. The two fades cross so that their sum stays near
    /// full: the card never looks empty halfway. Reduce Motion: no travel and no blur, and the old song is gone
    /// before the new one shows, since sharp words over sharp words would read as neither.
    private func pose(_ way: CardDeck.Passage, share: Double = 1) -> Pose {
        let enter = min(max(way.enter, 0), 1)
        let leave = min(max(way.leave, 0), 1)
        let going = ramp(leave, 0, calm ? 0.45 : 0.6)
        let coming = calm ? ramp(enter, 0.45, 0.9) : ramp(enter, 0.08, 0.6)
        var pose = Pose(opacity: share * coming * (1 - going))
        guard !calm else { return pose }
        pose.offset = CardMetrics.travel * (way.from * CGFloat(1 - enter) + way.to * CGFloat(leave))
        pose.drop = way.rise * CGFloat(1 - way.enter) + way.lift * CGFloat(leave)
        pose.blur = CardMetrics.swapBlur * CGFloat(max(1 - ramp(enter, 0.1, 0.85), going))
        return pose
    }

    /// Each song's share of what the songs have in common, from its passage: 1 for the song on show alone, and
    /// shares that add up to 1 while one song turns into the next.
    private func weights(_ ways: [CardDeck.Passage]) -> [Double] {
        let raw = ways.map { min(max($0.enter, 0), 1) * (1 - min(max($0.leave, 0), 1)) }
        let total = raw.reduce(0, +)
        return total > 0.001 ? raw.map { $0 / total } : raw
    }

    /// Draws `content` in a pose, with the HUD's own blur under it: as it is when the pose is at rest, else as one
    /// picture, moved, faded and out of focus.
    private func draw(
        _ pose: Pose, haze: CGFloat, in context: inout GraphicsContext,
        _ content: (inout GraphicsContext) -> Void
    ) {
        let opacity = pose.opacity
        guard opacity > 0.01 else { return }
        let blur = max(haze, pose.blur)
        if opacity > 0.999, blur < 0.05, abs(pose.offset) < 0.01, abs(pose.drop) < 0.01 { return content(&context) }
        var layer = context
        layer.opacity = opacity
        if blur > 0.05 { layer.addFilter(.blur(radius: blur)) }
        layer.drawLayer { inner in
            inner.translateBy(x: pose.offset, y: pose.drop)
            content(&inner)
        }
    }

    /// The cover's colour as light across the glass from behind the cover, the more as the cover comes in.
    private func paintGlow(
        _ tone: HUDTone?, cover: Double, share: Double, in context: inout GraphicsContext, box: CGRect
    ) {
        guard let tone, share * cover > 0.01 else { return }
        let centre = CGPoint(x: box.minX + CardMetrics.inset + CardMetrics.cover / 2, y: box.midY)
        var glow = context
        glow.blendMode = .plusLighter
        glow.fill(
            Path(box),
            with: .radialGradient(
                Gradient(colors: [
                    tone.color(CardMetrics.glow * share * cover), tone.color(0.16 * share * cover), tone.color(0),
                ]),
                center: centre, startRadius: 0, endRadius: CardMetrics.glowRadius))
    }

    /// A song's title, artist and album, and where the block of them stands. With a progress line the words hang
    /// from the top of the cover; without one they sit on its middle.
    private struct Words {
        var lines: [GraphicsContext.ResolvedText]
        var heights: [CGFloat]
        var top: CGFloat
        /// The title's baseline.
        var baseline: CGFloat
    }

    private func words(_ face: CardFace, in context: GraphicsContext, art: CGRect) -> Words {
        let card = face.card
        let lines = [
            context.resolve(
                Text(card.title.isEmpty ? "Unknown song" : card.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.96))),
            context.resolve(
                Text(card.artist).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(sharp ? 0.92 : 0.72))),
            context.resolve(Text(card.album).font(.system(size: 11.5)).foregroundStyle(.white.opacity(sharp ? 0.82 : 0.46))),
        ]
        let heights = lines.map { $0.measure(in: HUDText.room).height }
        let progress = card.duration.map { $0 > 0 } ?? false
        let top = snapped(progress ? art.minY - 1 : art.midY - heights.reduce(0, +) / 2, in: context)
        return Words(
            lines: lines, heights: heights, top: top, baseline: top + lines[0].firstBaseline(in: HUDText.room))
    }

    /// The words beside the cover; the title leaves room for the meter, which the card draws.
    private func paintWords(_ face: CardFace, in context: inout GraphicsContext, art: CGRect, box: CGRect) {
        let words = words(face, in: context, art: art)
        let left = art.maxX + CardMetrics.textGap
        let right = box.maxX - CardMetrics.trailing
        let meter = CardMetrics.meterBar * 3 + CardMetrics.meterGap * 2
        var top = words.top
        line(words.lines[0], at: CGPoint(x: left, y: top), room: right - left - meter - 10, in: &context)
        top += words.heights[0] + 1
        line(words.lines[1], at: CGPoint(x: left, y: top), room: right - left, in: &context)
        top += words.heights[1]
        line(words.lines[2], at: CGPoint(x: left, y: top), room: right - left, in: &context)
    }

    /// The cover in its rounded square over a quiet placeholder, which shows until the cover has loaded. Paused,
    /// it dims under a pause sign.
    private func paintCover(
        _ face: CardFace, share: Double, playing: Double, in context: inout GraphicsContext, rect: CGRect
    ) {
        let shape = RoundedRectangle(cornerRadius: CardMetrics.coverRadius, style: .continuous).path(in: rect)
        if share < 0.999 || face.cover == nil {
            context.fill(
                shape,
                with: .linearGradient(
                    Gradient(colors: [.white.opacity(0.14), .white.opacity(0.05)]),
                    startPoint: CGPoint(x: rect.minX, y: rect.minY), endPoint: CGPoint(x: rect.maxX, y: rect.maxY)))
            let note = context.resolve(
                Text(Image(systemName: "music.note")).font(.system(size: 24, weight: .medium))
                    .foregroundStyle(.white.opacity(0.32)))
            let size = note.measure(in: HUDText.room)
            context.draw(note, in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
        }
        if let image = face.cover, share > 0.01 {
            var art = context
            art.clip(to: shape)
            art.opacity = min(share, 1)
            // The cover comes out of a little blur as it fades in over the placeholder.
            if !calm, share < 0.98 { art.addFilter(.blur(radius: 8 * CGFloat(1 - share))) }
            let resolved = art.resolve(Image(decorative: image, scale: 1))
            art.draw(resolved, in: rect)
        }
        // A hairline keeps a dark cover from melting into the dark glass.
        context.stroke(
            RoundedRectangle(cornerRadius: CardMetrics.coverRadius - 0.25, style: .continuous)
                .path(in: rect.insetBy(dx: 0.25, dy: 0.25)),
            with: .color(.white.opacity(0.1)), lineWidth: 0.5)
        let paused = 1 - min(max(playing, 0), 1)
        guard paused > 0.01 else { return }
        context.fill(shape, with: .color(.black.opacity(0.36 * paused)))
        let sign = context.resolve(
            Text(Image(systemName: "pause.fill")).font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white.opacity(0.94 * paused)))
        let size = sign.measure(in: HUDText.room)
        let scale = 0.82 + 0.18 * paused
        var mark = context
        mark.translateBy(x: rect.midX, y: rect.midY)
        mark.scaleBy(x: scale, y: scale)
        mark.draw(sign, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
    }

    /// Three small bars beside the title while the song plays. A pause folds them down and away (left as dots
    /// they would read as a menu); the pause sign on the cover says it instead.
    private func paintMeter(playing: Double, in context: inout GraphicsContext, right: CGFloat, baseline: CGFloat) {
        let rise = CGFloat(max(playing, 0))
        let opacity = 0.8 * ramp(playing, 0.15, 0.7)
        guard opacity > 0.01 else { return }
        var x = right - (CardMetrics.meterBar * 3 + CardMetrics.meterGap * 2)
        for share in CardMetrics.meterBars {
            let height = CardMetrics.meterBar + (CardMetrics.meterHeight * share - CardMetrics.meterBar) * rise
            let bar = CGRect(x: x, y: baseline - height, width: CardMetrics.meterBar, height: height)
            context.fill(Capsule().path(in: bar), with: .color(.white.opacity(opacity)))
            x += CardMetrics.meterBar + CardMetrics.meterGap
        }
    }

    /// The time gone, the line of the song's progress in the cover's colour, and the time left. The line is the
    /// card's: while one song turns into the next it stays where it is, its fill glides from one song's place to the
    /// other's and its colour turns, and only the times dissolve from one song's into the next one's.
    private func paintProgress(
        _ songs: [CardDeck.Song], weights: [Double], in context: inout GraphicsContext,
        from rowStart: CGFloat, to rowEnd: CGFloat, y: CGFloat
    ) {
        struct Row {
            var song: CardDeck.Song
            var weight: Double
            var duration: Double
            var elapsed: Double
            var start: CGFloat
            var end: CGFloat
            var colour: HUDTone
        }
        func time(_ value: Double, long: Bool, minus: Bool = false) -> GraphicsContext.ResolvedText {
            context.resolve(
                Text((minus ? "\u{2212}" : "") + CardClock.format(value, long: long))
                    .font(.system(size: 10.5, weight: .medium, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.white.opacity(sharp ? 0.85 : 0.55)))
        }
        func slots(_ duration: Double) -> (gone: CGFloat, left: CGFloat) {
            // Both slots are as wide as the widest time the song can show, so the line never changes length.
            let long = duration >= 3600
            let widest = long ? duration : duration >= 600 ? 3599 : 599
            return (
                time(widest, long: long).measure(in: HUDText.room).width,
                time(widest, long: long, minus: true).measure(in: HUDText.room).width
            )
        }
        let rows = zip(songs, weights).compactMap { song, weight -> Row? in
            guard let duration = song.face.card.duration, duration > 0 else { return nil }
            let slot = slots(duration)
            // The cover's colour comes into the line with the cover.
            let colour =
                song.face.tone.map { HUDTone.white.mixed(with: $0, 0.55 * min(max(song.cover, 0), 1)) } ?? .white
            return Row(
                song: song, weight: weight, duration: duration, elapsed: song.face.elapsed(at: deck.time) ?? 0,
                start: rowStart + slot.gone + CardMetrics.progressGap,
                end: rowEnd - slot.left - CardMetrics.progressGap, colour: colour)
        }
        let present = rows.reduce(0) { $0 + $1.weight }
        guard present > 0.001 else { return }

        for row in rows {
            // Whole seconds both ways, so the two always add up to the song's length.
            let long = row.duration >= 3600
            let gone = time(row.elapsed, long: long)
            let left = time(row.duration.rounded(.down) - row.elapsed.rounded(.down), long: long, minus: true)
            let goneSize = gone.measure(in: HUDText.room)
            let leftSize = left.measure(in: HUDText.room)
            let top = snapped(y - goneSize.height / 2, in: context)
            let goneSlot = row.start - CardMetrics.progressGap - rowStart
            var still = pose(row.song.text)
            still.offset = 0
            draw(still, haze: 0, in: &context) { times in
                times.draw(
                    gone,
                    in: CGRect(
                        origin: CGPoint(x: snapped(rowStart + goneSlot - goneSize.width, in: times), y: top),
                        size: goneSize))
                times.draw(
                    left,
                    in: CGRect(origin: CGPoint(x: snapped(rowEnd - leftSize.width, in: times), y: top), size: leftSize))
            }
        }

        func blend(_ value: (Row) -> Double) -> Double { rows.reduce(0) { $0 + value($1) * $1.weight } / present }
        let start = CGFloat(blend { Double($0.start) })
        let end = CGFloat(blend { Double($0.end) })
        guard end > start + 10 else { return }
        let share = CGFloat(blend { min(max($0.elapsed / $0.duration, 0), 1) })
        let colour = HUDTone(
            red: blend(\.colour.red), green: blend(\.colour.green), blue: blend(\.colour.blue))
        let lit = 0.6 + 0.35 * min(max(deck.meter, 0), 1)
        let middle = snapped(y - CardMetrics.progressBar / 2, in: context) + CardMetrics.progressBar / 2
        func bar(_ length: CGFloat, _ height: CGFloat) -> Path {
            Capsule().path(in: CGRect(x: start, y: middle - height / 2, width: length, height: height))
        }
        let width = end - start
        let fill = max(width * share, CardMetrics.progressBar)
        // A song without a line fades it out as it comes in, and in as it goes.
        draw(Pose(opacity: min(present, 1)), haze: 0, in: &context) { line in
            line.fill(bar(width, CardMetrics.progressBar), with: .color(.white.opacity(0.16)))
            // The same light as the level's bar, quieter: a short glow along the line in the cover's colour.
            for (spread, blur, strength) in [(CGFloat(0.5), CGFloat(2), 0.3), (2, 5, 0.32)] {
                var glow = line
                glow.blendMode = .plusLighter
                glow.opacity = strength * lit
                glow.addFilter(.blur(radius: blur))
                glow.fill(bar(fill, CardMetrics.progressBar + spread * 2), with: .color(colour.color()))
            }
            line.fill(bar(fill, CardMetrics.progressBar), with: .color(colour.color(lit)))
        }
    }

    /// One line of text, faded out at its end when it is longer than its room.
    private func line(
        _ text: GraphicsContext.ResolvedText, at origin: CGPoint, room: CGFloat, in context: inout GraphicsContext
    ) {
        let size = text.measure(in: HUDText.room)
        let rect = CGRect(origin: CGPoint(x: snapped(origin.x, in: context), y: origin.y), size: size)
        guard size.width > room else { return context.draw(text, in: rect) }
        context.drawLayer { layer in
            layer.clip(to: Path(CGRect(x: rect.minX, y: rect.minY - 4, width: room, height: size.height + 8)))
            layer.draw(text, in: rect)
            layer.blendMode = .destinationOut
            let fade = CGRect(x: rect.minX + room - CardMetrics.fade, y: rect.minY - 4, width: CardMetrics.fade, height: size.height + 8)
            layer.fill(
                Path(fade),
                with: .linearGradient(
                    Gradient(colors: [.black.opacity(0), .black]), startPoint: CGPoint(x: fade.minX, y: 0),
                    endPoint: CGPoint(x: fade.maxX, y: 0)))
        }
    }

    private func snapped(_ value: CGFloat, in context: GraphicsContext) -> CGFloat {
        HUDText.snapped(value, in: context)
    }
}

/// Minutes and seconds as a player shows them: 3:07, 12:40, 1:02:09.
enum CardClock {
    static func format(_ seconds: Double, long: Bool) -> String {
        let whole = Int(max(seconds, 0).rounded(.down))
        let (hours, minutes, rest) = (whole / 3600, whole / 60 % 60, whole % 60)
        if long || hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, rest) }
        return String(format: "%d:%02d", whole / 60, rest)
    }
}

/// 0 at `from`, 1 at `to`, straight between.
func ramp(_ value: Double, _ from: Double, _ to: Double) -> Double {
    min(max((value - from) / (to - from), 0), 1)
}

extension HUDTone {
    /// A cover's colour made fit to glow on black: as bright as it can be, its hue kept, never quite saturated.
    static func glow(_ colour: TrackCard.Colour) -> HUDTone {
        let (r, g, b) = (colour.red, colour.green, colour.blue)
        let top = max(r, g, b)
        let bottom = min(r, g, b)
        guard top > 0.001 else { return HUDTone(red: 0.85, green: 0.85, blue: 0.85) }
        let saturation = min((top - bottom) / top, 0.75)
        // Lift to full brightness, then bring the channels towards white as far as the saturation allows.
        let scale = 1 / top
        let (lr, lg, lb) = (r * scale, g * scale, b * scale)
        let current = (1 - bottom / top)
        let keep = current > 0.001 ? saturation / current : 0
        return HUDTone(red: 1 - (1 - lr) * keep, green: 1 - (1 - lg) * keep, blue: 1 - (1 - lb) * keep)
    }
}

// MARK: - Samples

/// Invented songs with covers drawn here as gradients, for the snapshots. No real title, artist or cover.
@MainActor enum CardSamples {
    static func card(
        _ index: Int, reason: TrackCard.Reason = .changed, playing: Bool = true, cover: Bool = true,
        position: Double = 67
    ) -> TrackCard {
        let songs: [(String, String, String, Double)] = [
            ("Lanterns Over Velmar", "Oda Rennick", "Saltwater Atlas", 208),
            ("Cobalt Afternoon", "Fennick & Shore", "Small Hours", 243),
            (
                "The Long Way Back From Arden Hill (Live From The Copper Room, Extended Version)",
                "Juniper Vale & The Night Orchard feat. Ada Lin",
                "Every Light Left On \u{2014} Tenth Anniversary Edition", 412
            ),
        ]
        let song = songs[index % songs.count]
        let palette = palettes[index % palettes.count]
        return TrackCard(
            id: "sample:\(index)", title: song.0, artist: song.1, album: song.2, playing: playing,
            duration: song.3, position: position, stamp: Date(timeIntervalSinceReferenceDate: 0),
            artwork: cover ? art(palette) : nil, reason: reason, accent: cover ? palette.accent : nil)
    }

    private struct Palette {
        var from: (Double, Double, Double)
        var to: (Double, Double, Double)
        var spot: (Double, Double, Double)
        var accent: TrackCard.Colour
    }

    private static let palettes: [Palette] = [
        Palette(
            from: (0.98, 0.55, 0.22), to: (0.42, 0.09, 0.32), spot: (1, 0.86, 0.5),
            accent: TrackCard.Colour(red: 0.93, green: 0.45, blue: 0.24)),
        Palette(
            from: (0.12, 0.36, 0.86), to: (0.04, 0.08, 0.22), spot: (0.36, 0.9, 0.88),
            accent: TrackCard.Colour(red: 0.2, green: 0.5, blue: 0.9)),
        Palette(
            from: (0.3, 0.75, 0.45), to: (0.06, 0.2, 0.16), spot: (0.95, 0.92, 0.6),
            accent: TrackCard.Colour(red: 0.35, green: 0.72, blue: 0.45)),
    ]

    private static var covers: [Int: Data] = [:]

    /// A 300 × 300 JPEG like the covers that arrive: a diagonal gradient and a soft spot of light.
    private static func art(_ palette: Palette) -> Data? {
        let key = Int(palette.from.0 * 1000 + palette.from.2 * 10)
        if let kept = covers[key] { return kept }
        let side = 300
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        func colour(_ c: (Double, Double, Double), _ alpha: Double = 1) -> CGColor {
            CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: alpha)
        }
        let size = CGFloat(side)
        if let gradient = CGGradient(
            colorsSpace: space, colors: [colour(palette.from), colour(palette.to)] as CFArray, locations: [0, 1])
        {
            context.drawLinearGradient(
                gradient, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])
        }
        if let spot = CGGradient(
            colorsSpace: space, colors: [colour(palette.spot, 0.85), colour(palette.spot, 0)] as CFArray,
            locations: [0, 1])
        {
            context.drawRadialGradient(
                spot, startCenter: CGPoint(x: size * 0.7, y: size * 0.68), startRadius: 0,
                endCenter: CGPoint(x: size * 0.7, y: size * 0.68), endRadius: size * 0.42, options: [])
        }
        context.setFillColor(colour((1, 1, 1), 0.85))
        context.fill(CGRect(x: size * 0.12, y: size * 0.14, width: size * 0.46, height: size * 0.035))
        guard let image = context.makeImage(),
            let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
        else { return nil }
        covers[key] = data
        return data
    }
}
