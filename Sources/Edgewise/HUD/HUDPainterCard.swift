import AppKit
import EdgewiseCore

extension HUDPainter {
    // MARK: Card

    /// Where a song's cover or words stand at one moment, and how clearly.
    private struct Pose {
        var offset = CGPoint.zero
        var opacity = 1.0
        /// 0 sharp, 1 fully out of focus.
        var soft = 0.0
    }

    /// A passage as a pose. Coming in, a part is faint, away and out of focus at first and clear well before it has
    /// come to rest; going, it dissolves within the first part of its way, so only the start of its travel shows and
    /// two songs' words never stand readable on top of each other. Under Reduce Motion nothing travels or blurs.
    private func pose(inward: Double, outward: Double, from: CGFloat, to: CGFloat, rise: CGFloat, lift: CGFloat,
        quickExit: Bool = false) -> Pose
    {
        let enter = clamp01(inward)
        let leave = clamp01(outward)
        let calm = scene.calm
        let coming = calm ? ramp(enter, 0.4, 1) : ramp(enter, 0.04, 0.62)
        let going = ramp(leave, 0, calm ? 0.5 : quickExit ? 0.42 : 0.62)
        var pose = Pose(opacity: coming * (1 - going))
        guard !calm else { return pose }
        pose.soft = max(1 - ramp(inward, 0.05, 0.8), ramp(leave, 0, quickExit ? 0.42 : 0.62))
        pose.offset.x = CardLayout.travel * (from * CGFloat(1 - enter) + to * CGFloat(leave))
        // The words rise past their place by the spring's give and settle back.
        pose.offset.y = rise * CGFloat(1 - inward) - lift * CGFloat(leave)
        return pose
    }

    private func coverPose(_ song: CardSong) -> Pose {
        pose(inward: song.coverIn.value, outward: song.coverOut.value, from: song.from * CardLayout.coverTravel,
            to: song.to * CardLayout.coverTravel, rise: 0, lift: 0)
    }

    private func wordsPose(_ song: CardSong) -> Pose {
        pose(inward: song.wordsIn.value, outward: song.wordsOut.value, from: song.from, to: song.to, rise: song.rise,
            lift: song.lift, quickExit: song.to != 0)
    }

    func drawCard(in context: CGContext, share: Double) {
        let card = scene.card
        guard share > 0.004, !card.songs.isEmpty else { return }
        let box = scene.box(for: .card).rect
        group(share, in: box.insetBy(dx: -12, dy: -12), context) { drawCardContent(in: context, box: box) }
    }

    private func drawCardContent(in context: CGContext, box: CGRect) {
        let card = scene.card
        let art = CGRect(x: box.minX + CardLayout.inset, y: box.minY + CardLayout.inset, width: CardLayout.cover,
            height: CardLayout.cover)
        context.saveGState()
        defer { context.restoreGState() }
        // A failed command: the content shakes its head; the glass stays.
        context.translateBy(x: snap(CGFloat(card.shake.value)), y: 0)

        let coverWeights = Self.weights(card.songs.map { ($0.coverIn.value, $0.coverOut.value) })
        for (song, weight) in zip(card.songs, coverWeights) {
            drawGlow(song, share: weight * clamp01(song.coverIn.value), art: art, box: box, in: context)
        }
        for song in card.songs {
            let cover = coverPose(song)
            drawCover(song, pose: cover, art: art.offsetBy(dx: cover.offset.x, dy: 0), in: context)
        }
        drawBadges(card.songs, art: art, in: context)
        for song in card.songs {
            drawWords(song, pose: wordsPose(song), art: art, box: box, in: context)
        }
        // What belongs to the card comes and goes with the words of a card coming up or going on its own, so the
        // chip and the progress line never show ahead of the title or linger after it.
        var along = Pose()
        if card.songs.count == 1, let only = card.songs.last {
            along = wordsPose(only)
            along.offset.x = 0
        }
        guard along.opacity > 0.004 else { return }
        let reach = box.insetBy(dx: -8, dy: -8)
        group(along.opacity, in: reach, context) {
            context.saveGState()
            context.translateBy(x: 0, y: along.offset.y)
            drawProgress(card.songs, art: art, box: box, blur: along.soft, in: context)
            drawChip(box: box, in: context)
            context.restoreGState()
        }
    }

    /// Each song's share of what the songs have in common, from its passage: 1 for the song on show alone, shares
    /// that add up to 1 while one song turns into the next.
    private static func weights(_ ways: [(in: Double, out: Double)]) -> [Double] {
        let raw = ways.map { clamp01($0.in) * (1 - clamp01($0.out)) }
        let total = raw.reduce(0, +)
        return total > 0.001 ? raw.map { $0 / total } : raw
    }

    /// The song's colour as light across the glass from behind the cover.
    private func drawGlow(_ song: CardSong, share: Double, art: CGRect, box: CGRect, in context: CGContext) {
        guard share > 0.01 else { return }
        let strength = CardLayout.glowStrength * share * (1 - 0.5 * clamp01(scene.card.dim.value))
        let colours = [song.accent.cg(strength), song.accent.cg(strength * 0.35), song.accent.cg(0)]
        guard let gradient = CGGradient(colorsSpace: nil, colors: colours as CFArray, locations: [0, 0.45, 1]) else {
            return
        }
        context.saveGState()
        context.setBlendMode(.plusLighter)
        context.clip(to: box)
        let centre = CGPoint(x: art.midX, y: art.midY)
        context.drawRadialGradient(
            gradient, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: CardLayout.glowRadius,
            options: [])
        context.restoreGState()
    }

    /// The cover in its rounded square, over a placeholder for its app until it has loaded; dimmed under the play and
    /// pause sign; the playing app's icon on its corner.
    private func drawCover(_ song: CardSong, pose: Pose, art: CGRect, in context: CGContext) {
        guard pose.opacity > 0.004 else { return }
        let card = scene.card
        let shape = Self.rounded(art, CardLayout.coverRadius)
        context.saveGState()
        context.setAlpha(pose.opacity)
        context.beginTransparencyLayer(in: art.insetBy(dx: -12, dy: -12), auxiliaryInfo: nil)
        context.saveGState()
        context.addPath(shape)
        context.clip()
        let reveal = clamp01(song.artReveal.value)
        if song.artwork == nil || reveal < 0.999 { drawPlaceholder(song, art: art, in: context) }
        if let artwork = song.artwork, reveal > 0.004 {
            // Into focus: the soft copy gives way to the sharp one.
            let soft = max(pose.soft, 1 - reveal)
            if let blurred = artwork.soft, soft > 0.004 { image(blurred, in: art, alpha: reveal, in: context) }
            image(artwork.image, in: art, alpha: reveal * (1 - soft), in: context)
        }
        let dim = clamp01(card.dim.value)
        if dim > 0.004, song.item.isSameItem(as: card.current?.item ?? song.item) {
            context.setFillColor(CGColor(gray: 0, alpha: 0.4 * dim))
            context.fill(art)
        }
        context.restoreGState()
        // A hairline keeps a dark cover from melting into the dark glass.
        context.addPath(Self.rounded(art.insetBy(dx: 0.25, dy: 0.25), CardLayout.coverRadius - 0.25))
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.12))
        context.setLineWidth(0.5)
        context.strokePath()
        if song.item.isSameItem(as: card.current?.item ?? song.item) { drawSign(art: art, in: context) }
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// No cover: the app's own colour, dark, with its icon; a note when the app is unknown.
    private func drawPlaceholder(_ song: CardSong, art: CGRect, in context: CGContext) {
        let bundle = song.item.bundleID
        let tone = bundle.flatMap { assets.iconColour($0) } ?? HUDColor(red: 0.5, green: 0.5, blue: 0.55)
        let colours = [tone.dimmed(0.62).cg(), tone.dimmed(0.28).cg()]
        if let gradient = CGGradient(colorsSpace: nil, colors: colours as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(
                gradient, start: CGPoint(x: art.minX, y: art.minY), end: CGPoint(x: art.maxX, y: art.maxY), options: [])
        }
        if let bundle, let icon = assets.icon(bundle, size: 44, scale: scale) {
            let rect = CGRect(x: art.midX - 22, y: art.midY - 22, width: 44, height: 44)
            image(icon.image, in: rect, alpha: 0.95, in: context)
        } else if let note = assets.symbol("music.note", size: 26, weight: .medium, scale: scale) {
            draw(note, at: CGPoint(x: art.midX - note.size.width / 2, y: art.midY - note.size.height / 2), tone: .white,
                alpha: 0.4, in: context)
        }
    }

    /// The play triangle and the pause bars as one shape that folds from one into the other.
    private func drawSign(art: CGRect, in context: CGContext) {
        let card = scene.card
        let shown = clamp01(card.signShown.value)
        guard shown > 0.004 else { return }
        let grow = 0.82 + 0.18 * shown
        let disc = CardLayout.signDisc * grow
        let centre = CGPoint(x: art.midX, y: art.midY)
        context.saveGState()
        context.setAlpha(shown)
        context.addEllipse(in: CGRect(x: centre.x - disc / 2, y: centre.y - disc / 2, width: disc, height: disc))
        context.setFillColor(CGColor(gray: 0, alpha: 0.42))
        context.fillPath()
        let path = Self.signPath(fold: card.sign.value, width: CardLayout.signWidth * grow,
            height: CardLayout.signHeight * grow, bar: CardLayout.signBar * grow, centre: centre)
        context.addPath(path)
        context.setFillColor(CGColor(gray: 1, alpha: 0.96))
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.96))
        context.setLineWidth(1.4)
        context.setLineJoin(.round)
        context.drawPath(using: .fillStroke)
        context.restoreGState()
    }

    /// `fold` 0 is the triangle, 1 the bars; between, each half of the triangle turns into one bar.
    static func signPath(fold: Double, width: CGFloat, height: CGFloat, bar: CGFloat, centre: CGPoint) -> CGPath {
        let t = CGFloat(fold)
        // The triangle sits a little right of centre, where it looks centred.
        let nudge = width * 0.1 * (1 - t)
        let left = centre.x - width / 2 + nudge
        let top = centre.y - height / 2
        func mix(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: left + x, y: top + y) }
        let w = width
        let h = height
        let halves: [([CGPoint], [CGPoint])] = [
            ([point(0, 0), point(w / 2, h / 4), point(w / 2, h * 3 / 4), point(0, h)],
             [point(0, 0), point(bar, 0), point(bar, h), point(0, h)]),
            ([point(w / 2, h / 4), point(w, h / 2), point(w, h / 2), point(w / 2, h * 3 / 4)],
             [point(w - bar, 0), point(w, 0), point(w, h), point(w - bar, h)]),
        ]
        let path = CGMutablePath()
        for (play, pause) in halves {
            let corners = zip(play, pause).map { mix($0, $1) }
            path.addLines(between: corners)
            path.closeSubpath()
        }
        return path
    }

    /// The playing app's icon on the cover's corner, in a ring of dark glass. While one song turns into the next
    /// in the same app the badge stays where it is; from one app to another each badge goes with its cover.
    private func drawBadges(_ songs: [CardSong], art: CGRect, in context: CGContext) {
        let shown = songs.filter { $0.item.bundleID != nil && ($0.artwork != nil || $0.artReveal.value < 0.999) }
        guard let first = shown.first else { return }
        if shown.allSatisfy({ $0.item.bundleID == first.item.bundleID }) {
            let opacity = shown.map { coverPose($0).opacity }.max() ?? 0
            drawBadge(first.item.bundleID, art: art, opacity: opacity, in: context)
            return
        }
        for song in shown {
            let cover = coverPose(song)
            drawBadge(song.item.bundleID, art: art.offsetBy(dx: cover.offset.x, dy: 0), opacity: cover.opacity,
                in: context)
        }
    }

    private func drawBadge(_ bundle: String?, art: CGRect, opacity: Double, in context: CGContext) {
        guard opacity > 0.004, let bundle, let icon = assets.icon(bundle, size: CardLayout.badge, scale: scale) else {
            return
        }
        let size = CardLayout.badge
        let rect = CGRect(
            x: art.maxX - size + CardLayout.badgeOverhang, y: art.maxY - size + CardLayout.badgeOverhang, width: size,
            height: size)
        let ring = rect.insetBy(dx: -CardLayout.badgeRing, dy: -CardLayout.badgeRing)
        group(opacity, in: ring.insetBy(dx: -1, dy: -1), context) {
            context.addPath(Self.rounded(ring, ring.width * 0.3))
            context.setFillColor(CGColor(gray: 0.06, alpha: 0.9))
            context.fillPath()
            image(icon.image, in: rect, alpha: 1, in: context)
        }
    }

    /// Title, artist and album beside the cover; a failure line takes the artist's place, the artist lifting away
    /// as the failure comes up. Without a progress line the block sits on the cover's middle.
    private func drawWords(_ song: CardSong, pose: Pose, art: CGRect, box: CGRect, in context: CGContext) {
        guard pose.opacity > 0.004 else { return }
        let card = scene.card
        let current = song.item.isSameItem(as: card.current?.item ?? song.item)
        let left = art.maxX + CardLayout.textGap
        let right = box.maxX - CardLayout.trailing
        let chipRoom = current ? (chipWidth + 8) * CGFloat(clamp01(card.chip.value)) : 0
        let hasLine = (song.item.duration ?? 0) > 0
        let drop: CGFloat = hasLine ? 0 : 9
        let blur = CardLayout.wordsBlur * CGFloat(pose.soft)
        let block = CGRect(x: left - 12, y: box.minY, width: right - left + 24, height: box.height)
        group(pose.opacity, in: block.offsetBy(dx: pose.offset.x, dy: pose.offset.y + drop), context) {
            context.saveGState()
            context.translateBy(x: pose.offset.x, y: pose.offset.y + drop)
            let title = assets.line(song.item.title.isEmpty ? "Not Playing" : song.item.title, .title)
            text(title, at: CGPoint(x: left, y: box.minY + CardLayout.titleBaseline), tone: .white, alpha: 0.96,
                room: right - left - chipRoom, blur: blur, in: context)
            let failure = current ? clamp01(card.failureShown.value) : 0
            let shift = scene.calm ? 0 : CardLayout.lineShift
            let swap = scene.calm ? 0 : CGFloat(2.5 * min(failure, 1 - failure) * 2)
            if failure < 0.996, !song.item.artist.isEmpty {
                let artist = assets.line(song.item.artist, .artist)
                let y = box.minY + CardLayout.artistBaseline - shift * CGFloat(failure)
                text(artist, at: CGPoint(x: left, y: y), tone: .white,
                    alpha: (contrast ? 0.92 : 0.7) * (1 - ramp(failure, 0, 0.7)), room: right - left,
                    blur: max(blur, swap), in: context)
            }
            if failure > 0.004, let message = card.failure {
                let y = box.minY + CardLayout.artistBaseline + shift * CGFloat(1 - failure)
                let shown = ramp(failure, 0.3, 1)
                var x = left
                if let mark = assets.symbol("exclamationmark.circle.fill", size: 11.5, weight: .semibold, scale: scale)
                {
                    let top = y - capHeight(.failure) / 2 - mark.size.height / 2
                    draw(mark, at: CGPoint(x: x, y: top), tone: .caution, alpha: shown, in: context)
                    x += mark.size.width + 5
                }
                text(assets.line(message, .failure), at: CGPoint(x: x, y: y), tone: .caution, alpha: shown,
                    room: right - x, blur: max(blur, swap), in: context)
            }
            if !song.item.album.isEmpty {
                let album = assets.line(song.item.album, .album)
                text(album, at: CGPoint(x: left, y: box.minY + CardLayout.albumBaseline), tone: .white,
                    alpha: contrast ? 0.8 : 0.44, room: right - left, blur: blur, in: context)
            }
            context.restoreGState()
        }
    }

    private var chipWidth: CGFloat {
        CardLayout.chipPadding * 2 + 12 + CardLayout.chipGap + assets.width("+888", .chip)
    }

    /// The running total of skip taps: it springs on each tap.
    private func drawChip(box: CGRect, in context: CGContext) {
        let card = scene.card
        let shown = clamp01(card.chip.value)
        guard shown > 0.004, let total = card.chipTotal else { return }
        let width = chipWidth
        let height = CardLayout.chipHeight
        let centre = CGPoint(
            x: box.maxX - CardLayout.trailing - width / 2,
            y: box.minY + CardLayout.titleBaseline - capHeight(.title) / 2)
        let grow = (0.86 + 0.14 * shown) * (1 + max(card.chipPulse.value, -0.2))
        let accent = card.current?.accent ?? .white
        let reach = CGRect(x: centre.x - width, y: centre.y - height, width: width * 2, height: height * 2)
        group(shown, in: reach, context) { drawChipContent(total, width: width, height: height, centre: centre,
            grow: grow, accent: accent, in: context) }
    }

    private func drawChipContent(_ total: Double, width: CGFloat, height: CGFloat, centre: CGPoint, grow: CGFloat,
        accent: HUDColor, in context: CGContext)
    {
        context.saveGState()
        context.translateBy(x: centre.x, y: centre.y)
        context.scaleBy(x: grow, y: grow)
        let rect = CGRect(x: -width / 2, y: -height / 2, width: width, height: height)
        context.addPath(Self.rounded(rect, height / 2))
        context.setFillColor(HUDColor.white.mixed(with: accent, 0.55).cg(0.2))
        context.fillPath()
        let seconds = Int(abs(total).rounded())
        let label = total > 0 ? "+\(seconds)" : total < 0 ? "\u{2212}\(seconds)" : "0"
        let line = assets.line(label, .chip)
        let content = 12 + CardLayout.chipGap + line.width
        var x = -content / 2
        if let glyph = assets.symbol(total < 0 ? "gobackward" : "goforward", size: CardLayout.chipGlyph,
            weight: .bold, scale: scale)
        {
            draw(glyph, at: CGPoint(x: x + (12 - glyph.size.width) / 2, y: -glyph.size.height / 2), tone: .white,
                alpha: 0.95, in: context)
        }
        x += 12 + CardLayout.chipGap
        text(line, at: CGPoint(x: x, y: capHeight(.chip) / 2), tone: .white, alpha: 0.98, in: context)
        context.restoreGState()
    }

    /// The time gone, the line of the song's progress in its colour, and the time left. The line is the card's:
    /// while one song turns into the next it stays where it is, its fill glides from one song's place to the other's
    /// and its colour turns; only the times dissolve from one song's into the next one's.
    private func drawProgress(_ songs: [CardSong], art: CGRect, box: CGRect, blur: Double, in context: CGContext) {
        let weights = Self.weights(songs.map { ($0.wordsIn.value, $0.wordsOut.value) })
        let card = scene.card
        let time = scene.time
        let rowLeft = art.maxX + CardLayout.textGap
        let rowRight = box.maxX - CardLayout.trailing
        let y = box.maxY - CardLayout.progressFromBottom
        struct Row {
            var weight: Double
            var share: Double
            var colour: HUDColor
            var start: CGFloat
            var end: CGFloat
        }
        var rows: [Row] = []
        for (song, weight) in zip(songs, weights) {
            guard let duration = song.item.duration, duration > 0, let position = song.position(at: time) else {
                continue
            }
            // Both slots are as wide as the widest time the song can show, so the line never changes length.
            let long = duration >= 3600
            let widest = Self.clock(long ? duration : duration >= 600 ? 3599 : 599, long: long)
            let goneSlot = assets.width(widest, .time).rounded(.up)
            let leftSlot = assets.width("\u{2212}" + widest, .time).rounded(.up)
            let gone = assets.line(Self.clock(position, long: long), .time)
            // Whole seconds both ways, so the two always add up to the song's length.
            let left = assets.line(
                "\u{2212}" + Self.clock(duration.rounded(.down) - position.rounded(.down), long: long), .time)
            // Alone, the times come and go with the row; while songs swap, each song's times with its own words.
            let words = wordsPose(song)
            let alpha = (contrast ? 0.85 : 0.52) * (songs.count == 1 ? 1 : words.opacity)
            let soft = CardLayout.wordsBlur * CGFloat(songs.count == 1 ? blur : words.soft)
            let baseline = y + capHeight(.time) / 2
            // The time gone keeps to the words' left edge; its slot, not its width, sets where the line starts.
            text(gone, at: CGPoint(x: rowLeft, y: baseline), tone: .white, alpha: alpha, blur: soft, in: context)
            text(left, at: CGPoint(x: rowRight - left.width, y: baseline), tone: .white, alpha: alpha, blur: soft,
                in: context)
            let shown = song.item.isSameItem(as: card.current?.item ?? song.item)
                ? card.shownPosition(at: time) ?? position : position
            rows.append(Row(
                weight: weight, share: clamp01(shown / duration),
                colour: HUDColor.white.mixed(with: song.accent, 0.7 * clamp01(song.coverIn.value)),
                start: rowLeft + goneSlot + CardLayout.progressGap,
                end: rowRight - leftSlot - CardLayout.progressGap))
        }
        let present = rows.reduce(0) { $0 + $1.weight }
        guard present > 0.001 else { return }
        func blend(_ value: (Row) -> Double) -> Double { rows.reduce(0) { $0 + value($1) * $1.weight } / present }
        let start = CGFloat(blend { Double($0.start) })
        let end = CGFloat(blend { Double($0.end) })
        guard end > start + 10 else { return }
        let share = CGFloat(blend(\.share))
        let colour = HUDColor(red: blend(\.colour.red), green: blend(\.colour.green), blue: blend(\.colour.blue))
        let playing = 1 - 0.4 * clamp01(card.dim.value)
        let thickness = CardLayout.progressThickness
        let middle = snap(y - thickness / 2) + thickness / 2
        func bar(_ length: CGFloat) -> CGPath {
            let rect = CGRect(x: start, y: middle - thickness / 2, width: max(length, thickness), height: thickness)
            return CGPath(roundedRect: rect, cornerWidth: thickness / 2, cornerHeight: thickness / 2, transform: nil)
        }
        context.saveGState()
        context.setAlpha(min(present, 1))
        context.addPath(bar(end - start))
        context.setFillColor(CGColor(gray: 1, alpha: contrast ? 0.3 : 0.16))
        context.fillPath()
        let fill = (end - start) * share
        glow(bar(fill), blur: 4, colour: colour.cg(0.45 * playing), in: context)
        context.addPath(bar(fill))
        context.setFillColor(colour.cg(0.95 * playing))
        context.fillPath()
        context.restoreGState()
    }

    /// Minutes and seconds as a player shows them: 3:07, 12:40, 1:02:09.
    static func clock(_ seconds: Double, long: Bool) -> String {
        let whole = Int(max(seconds, 0).rounded(.down))
        let (hours, minutes, rest) = (whole / 3600, whole / 60 % 60, whole % 60)
        if long || hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, rest) }
        return String(format: "%d:%02d", whole / 60, rest)
    }

    // MARK: Scrub

    func drawScrub(in context: CGContext, opacity: Double) {
        let scrub = scene.scrub
        let items = scrub.hud.items
        guard !items.isEmpty else { return }
        let box = scene.box(for: .scrub).rect
        let pitch = ScrubLayout.pitch
        let first = CGFloat(scrub.scroll.value)
        let overflow = items.count > scrub.visible
        let rowLeft = box.minX + ScrubLayout.paddingX
        let rowRight = box.maxX - ScrubLayout.paddingX
        let iconY = box.minY + ScrubLayout.paddingTop + ScrubLayout.icon / 2
        let highlight = CGFloat(scrub.highlight.value)
        let dim = clamp01(scrub.dim.value)
        func centreX(_ index: CGFloat) -> CGFloat { rowLeft + pitch * (index - first) + pitch / 2 }
        /// Items near the ends of a row with more than it can show fade away, so the row reads as going on.
        func edgeAlpha(_ x: CGFloat) -> Double {
            guard overflow else { return 1 }
            let distance = min(x - rowLeft, rowRight - x)
            return ramp(Double(distance), Double(pitch * 0.2), Double(pitch * 0.2 + ScrubLayout.edgeFade))
        }
        group(opacity, in: box.insetBy(dx: -12, dy: -12), context) {
            drawScrubContent(box: box, first: first, highlight: highlight, dim: dim, centreX: centreX,
                edgeAlpha: edgeAlpha, iconY: iconY, in: context)
        }
    }

    private func drawScrubContent(box: CGRect, first: CGFloat, highlight: CGFloat, dim: Double,
        centreX: (CGFloat) -> CGFloat, edgeAlpha: (CGFloat) -> Double, iconY: CGFloat, in context: CGContext)
    {
        let scrub = scene.scrub
        let items = scrub.hud.items
        // The highlight, leading the finger.
        let hx = centreX(highlight)
        let size = ScrubLayout.highlight * (1 + CGFloat(max(scrub.pop.value, 0)) * 0.5 * ScrubLayout.popGrowth)
        let rect = CGRect(x: hx - size / 2, y: iconY - size / 2, width: size, height: size)
        let ready = clamp01(scrub.ready.value)
        if ready > 0.01 {
            glow(Self.rounded(rect, ScrubLayout.highlightRadius), blur: 10, colour: CGColor(gray: 1, alpha: 0.28 * ready),
                in: context)
        }
        context.addPath(Self.rounded(rect, ScrubLayout.highlightRadius))
        context.setFillColor(CGColor(gray: 1, alpha: (0.17 + 0.08 * ready) * (1 - 0.7 * dim)))
        context.fillPath()
        context.addPath(Self.rounded(rect.insetBy(dx: 0.25, dy: 0.25), ScrubLayout.highlightRadius - 0.25))
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.22 * (1 - 0.7 * dim)))
        context.setLineWidth(0.5)
        context.strokePath()

        let lower = max(Int(first.rounded(.down)) - 1, 0)
        let upper = min(Int((first + CGFloat(scrub.visible)).rounded(.up)) + 1, items.count)
        for index in lower..<upper {
            let item = items[index]
            let x = centreX(CGFloat(index))
            let alpha = edgeAlpha(x) * (1 - 0.5 * dim)
            guard alpha > 0.004 else { continue }
            let near = max(0, 1 - abs(CGFloat(index) - highlight))
            var grow = 1 + ScrubLayout.selectedGrowth * near
            if index == scrub.hud.selected { grow *= 1 + ScrubLayout.popGrowth * CGFloat(max(scrub.pop.value, -0.3)) }
            let side = ScrubLayout.icon * grow
            let frame = CGRect(x: x - side / 2, y: iconY - side / 2, width: side, height: side)
            if item.isApp, let icon = assets.icon(item.id, size: ScrubLayout.icon * 1.25, scale: scale) {
                image(icon.image, in: frame, alpha: alpha, in: context)
            } else {
                drawMonogram(item.title, in: frame.insetBy(dx: 3 * grow, dy: 3 * grow), alpha: alpha, in: context)
            }
        }
        // The pick's name under the row.
        if scrub.hud.items.indices.contains(scrub.hud.selected) {
            let title = assets.line(scrub.hud.items[scrub.hud.selected].title, .scrubTitle)
            let room = box.width - 32
            let x = box.midX - min(title.width, room) / 2
            text(title, at: CGPoint(x: x, y: box.maxY - ScrubLayout.titleBaselineFromBottom), tone: .white,
                alpha: 0.92 * (1 - 0.4 * dim), room: room, in: context)
        }
    }

    /// A tab, or anything without an icon: a quiet tile with its first letter.
    private func drawMonogram(_ title: String, in rect: CGRect, alpha: Double, in context: CGContext) {
        context.saveGState()
        context.setAlpha(alpha)
        context.addPath(Self.rounded(rect, rect.width * 0.26))
        context.setFillColor(CGColor(gray: 1, alpha: 0.13))
        context.fillPath()
        let letter = title.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "•"
        let line = assets.line(letter, .monogram)
        let scaleFactor = rect.width / (ScrubLayout.icon - 6)
        context.translateBy(x: rect.midX, y: rect.midY)
        context.scaleBy(x: scaleFactor, y: scaleFactor)
        text(line, at: CGPoint(x: -line.width / 2, y: capHeight(.monogram) / 2), tone: .white, alpha: 0.88,
            in: context)
        context.restoreGState()
    }
}
