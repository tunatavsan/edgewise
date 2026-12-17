import AppKit
import EdgewiseCore
import SwiftUI

/// The song card above the Dock: the cover with the playing app's badge, title and artist, a thin progress line with
/// the elapsed and remaining time, and the play state. A skip tap pops a chip out of the card's side that counts the
/// run of taps; a ghost mark on the line shows where playback is going while the line glides there.
struct CardView: View {
    let frame: CardFrame
    let screen: HUDScreen
    let calm: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var still: Bool { calm || reduceMotion }

    var body: some View {
        let rest = screen.card
        let rise = frame.rise
        let lift = still ? 0 : (1 - rise) * HUDMetrics.riseTravel
        let scale = still ? 1 : Ramp.mix(HUDMetrics.riseScale, 1, min(1, rise))
        let opacity = still ? Ramp.unit(rise) : Ramp.unit(rise * 1.5)
        let centre = CGPoint(x: rest.midX, y: rest.midY + lift)
        ZStack(alignment: .topLeading) {
            ForEach(Array(frame.chips.enumerated()), id: \.offset) { _, chip in
                chipView(chip, card: rest, centre: centre, scale: scale)
                    .opacity(opacity)
            }
            card
                .frame(width: rest.width, height: rest.height)
                .hudGlass(
                    HUDShape(radius: HUDMetrics.cardRadius),
                    sample: .at(centre: centre, size: rest.size, scale: CGSize(width: scale, height: scale)))
                .scaleEffect(scale)
                .opacity(opacity)
                .position(centre)
        }
    }

    // MARK: Card

    private var card: some View {
        let metaWidth =
            HUDMetrics.card.width - HUDMetrics.cardLeading - HUDMetrics.cardTrailing - HUDMetrics.cover
            - HUDMetrics.playState - HUDMetrics.cardSpacing * 2
        return HStack(spacing: HUDMetrics.cardSpacing) {
            ZStack {
                if let previous = frame.previousSong {
                    CoverView(picture: previous.cover, previous: nil, coverSwap: 1, bundleID: previous.bundleID)
                        .modifier(SongSwap(change: frame.change, swap: frame.songSwap, leaving: true, still: still))
                }
                CoverView(
                    picture: frame.song.cover, previous: frame.previousCover, coverSwap: frame.coverSwap,
                    bundleID: frame.song.bundleID
                )
                .modifier(SongSwap(change: frame.change, swap: arriving, leaving: false, still: still))
            }
            .frame(width: HUDMetrics.cover, height: HUDMetrics.cover)
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .leading) {
                    if let previous = frame.previousSong {
                        Words(song: previous, width: metaWidth)
                            .modifier(SongSwap(change: frame.change, swap: frame.songSwap, leaving: true, still: still))
                    }
                    Words(song: frame.song, width: metaWidth)
                        .modifier(SongSwap(change: frame.change, swap: arriving, leaving: false, still: still))
                }
                if frame.progress != nil, frame.duration != nil { progress(width: metaWidth).padding(.top, 11) }
            }
            .frame(width: metaWidth, alignment: .leading)
            playState.frame(width: HUDMetrics.playState, height: HUDMetrics.playState)
        }
        .padding(.leading, HUDMetrics.cardLeading)
        .padding(.trailing, HUDMetrics.cardTrailing)
        .foregroundStyle(.white)
    }

    /// The new song's share of the change: whole when nothing is changing.
    private var arriving: Double { frame.previousSong == nil ? 1 : frame.songSwap }

    private var playState: some View {
        ZStack {
            if let was = frame.wasPlaying {
                Image(systemName: was ? "pause.fill" : "play.fill")
                    .opacity(max(0, 1 - frame.playSwap / 0.5))
            }
            Image(systemName: frame.playing ? "pause.fill" : "play.fill")
                .modifier(PopEffect(landed: frame.wasPlaying == nil ? 1 : frame.playSwap, moves: !still))
        }
        .font(.system(size: 21, weight: .semibold))
    }

    @ViewBuilder private func progress(width: CGFloat) -> some View {
        if let progress = frame.progress, let duration = frame.duration, duration > 0 {
            let sample = duration >= 3600 ? "0:00:00" : duration >= 600 ? "00:00" : "0:00"
            let timeWidth = HUDType.time.width(sample)
            let remainingWidth = HUDType.time.width("\u{2212}" + sample)
            let line = max(width - timeWidth - remainingWidth - 20, 20)
            let elapsed = min(frame.elapsed ?? progress * duration, duration)
            HStack(spacing: 10) {
                Text(HUDFormat.clock(elapsed)).hud(.time).frame(width: timeWidth, alignment: .leading)
                Capsule()
                    .fill(.white.opacity(0.18))
                    .frame(width: line, height: HUDMetrics.progressHeight)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(.white)
                            .frame(width: max(line * progress, HUDMetrics.progressHeight), height: HUDMetrics.progressHeight)
                    }
                    .overlay(alignment: .leading) {
                        // Where a skip on its way lands.
                        if let ghost = frame.ghost {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(.white.opacity(0.5))
                                .frame(width: HUDMetrics.ghost.width, height: HUDMetrics.ghost.height)
                                .offset(x: line * ghost - HUDMetrics.ghost.width / 2)
                        }
                    }
                Text("\u{2212}" + HUDFormat.clock(duration - elapsed))
                    .hud(.time)
                    .frame(width: remainingWidth, alignment: .trailing)
            }
            .opacity(0.85)
            .frame(height: 14)
        } else {
            Color.clear.frame(height: 14)
        }
    }

    // MARK: Chip

    private func chipView(_ chip: ChipFrame, card: CGRect, centre: CGPoint, scale: CGFloat) -> some View {
        let text = HUDFormat.skip(chip.total)
        let size = CGSize(width: 12 + 22 + 8 + HUDType.chip.width(text) + 16, height: HUDMetrics.chipHeight)
        // Beside the card on the tap's side, its middle on the card's middle; it moves and scales with the card.
        let restCentre = CGPoint(
            x: chip.forward
                ? card.maxX + HUDMetrics.chipGap + size.width / 2 : card.minX - HUDMetrics.chipGap - size.width / 2,
            y: card.midY)
        let at = CGPoint(
            x: centre.x + (restCentre.x - card.midX) * scale, y: centre.y + (restCentre.y - card.midY) * scale)
        let anchor: UnitPoint = chip.forward ? .leading : .trailing
        let grown = still ? 1 : 0.3 + 0.7 * chip.landed
        let direction = chip.forward ? "goforward" : "gobackward"
        let numbered = "\(direction).\(Int(chip.step.rounded()))"
        let symbol = NSImage(systemSymbolName: numbered, accessibilityDescription: nil) == nil ? direction : numbered
        return HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .semibold))
                .frame(width: 22, height: 22)
            Text(text)
                .hud(.chip)
                .contentTransition(.digits(chip.total, reduceMotion: still))
                .animation(Motion.level.animation(reduceMotion: still), value: chip.total)
        }
        .foregroundStyle(.white)
        .fixedSize()
        .frame(width: size.width, height: size.height)
        .hudGlass(
            .capsule,
            sample: .at(
                centre: at, size: size, scale: CGSize(width: scale * grown, height: scale * grown), anchor: anchor))
        .modifier(PopEffect(landed: chip.landed, moves: !still, anchor: anchor))
        .scaleEffect(scale)
        .position(at)
    }
}

/// One song's cover and words making way for the next: sideways the way the finger went for next and previous (the
/// shared push), rising for a song that changed by itself (the shared swap).
private struct SongSwap: ViewModifier {
    let change: SongChange
    let swap: Double
    let leaving: Bool
    let still: Bool

    func body(content: Content) -> some View {
        switch change {
        case .sideways(let side):
            // The shared push, staggered: the old song is all but gone before the new one shows, so two titles are
            // never read over each other.
            let shift = (still ? 0 : HUDMetrics.songTravel) * CGFloat(leaving ? side : -side)
            content.modifier(
                PushEffect(shift: shift, shown: leaving ? 1 - Ramp.between(swap, 0, 0.55) : Ramp.between(swap, 0.3, 1)))
        case .rise:
            let distance = still ? 0 : HUDMetrics.songRise
            content.modifier(
                SwapEffect(role: leaving ? .leaving : .arriving, away: leaving ? swap : 1 - swap, distance: distance))
        }
    }
}

private struct Words: View {
    let song: SongFace
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(song.title.isEmpty ? "Untitled" : song.title).hud(.title)
            Text(song.artist).hud(.artist).opacity(0.68)
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(width: width, alignment: .leading)
    }
}

/// The cover, or a placeholder when the song truly has none, with the playing app's icon on its corner. A cover
/// that arrives after its song replaces the placeholder quickly, never with a slow fade.
private struct CoverView: View {
    let picture: HUDPicture?
    /// The cover being replaced (`.some(nil)`: the placeholder), while it is.
    let previous: HUDPicture??
    let coverSwap: Double
    let bundleID: String?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                if let previous { art(previous) }
                art(picture).opacity(previous == nil ? 1 : coverSwap)
            }
            .frame(width: HUDMetrics.cover, height: HUDMetrics.cover)
            .clipShape(RoundedRectangle(cornerRadius: HUDMetrics.coverRadius, style: .continuous))
            .shadow(color: .black.opacity(0.4), radius: 6, x: 0, y: 4)
            if let bundleID {
                HUDAppIcon(bundleID: bundleID, points: HUDMetrics.badge + 4)
                    .shadow(color: .black.opacity(0.4), radius: 3, x: 0, y: 2)
                    .padding(2)
            }
        }
    }

    @ViewBuilder private func art(_ picture: HUDPicture?) -> some View {
        if let picture {
            Image(decorative: picture.image, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: HUDMetrics.cover, height: HUDMetrics.cover)
        } else {
            ZStack {
                LinearGradient(
                    colors: [Color(white: 0.24), Color(white: 0.13)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
    }
}
