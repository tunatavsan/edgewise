import AppKit
import EdgewiseCore
import SwiftUI

/// The song card on the island: the cover with the playing app's badge, title, artist, a thin progress line with the
/// elapsed and remaining time, and the play state. A skip tap puts its count ("+10 s") in the remaining time's place
/// and counts on with a small pulse; a ghost mark on the line shows where playback is going while the line glides
/// there. Next and previous slide the song's content a few points the way the finger went as it crossfades.
///
/// Behind it all, inside the glass, a lava lamp of the cover's own colours drifts slowly; the progress line takes the
/// cover's colour with a glow. A new cover's colours flow in as its picture crossfades.
struct CardView: View {
    let frame: CardFrame
    let calm: Bool
    /// The card is up on the island: the lava lamp moves.
    var running = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var still: Bool { calm || reduceMotion }

    /// The cover's palette, flowing from the previous cover's while the picture crossfades.
    private var palette: CoverPalette {
        let current = frame.song.cover?.palette ?? .neutral
        guard let previous = frame.previousCover else { return current }
        return (previous?.palette ?? .neutral).mix(current, frame.coverSwap)
    }

    var body: some View {
        let size = HUDMetrics.card
        let palette = palette
        ZStack(alignment: .topLeading) {
            if let previous = frame.previousSong {
                SongRow(
                    song: previous, times: frame.previousTimes, ghost: nil, skip: nil, previousCover: nil, coverSwap: 1,
                    accent: palette.accent.color, still: still
                )
                .modifier(SongSwap(change: frame.change, swap: frame.songSwap, leaving: true, still: still))
            }
            SongRow(
                song: frame.song, times: frame.times, ghost: frame.ghost, skip: frame.skip,
                previousCover: frame.previousCover, coverSwap: frame.coverSwap, accent: palette.accent.color,
                still: still
            )
            .modifier(
                SongSwap(
                    change: frame.change, swap: frame.previousSong == nil ? 1 : frame.songSwap, leaving: false,
                    still: still))
            playState
                .frame(width: HUDMetrics.playState, height: HUDMetrics.playState)
                .offset(
                    x: size.width - HUDMetrics.cardTrailing - HUDMetrics.playState + 4,
                    y: HUDMetrics.titleCentre - HUDMetrics.playState / 2)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .foregroundStyle(.white)
        .background { LavaLamp(palette: palette, running: running && !still).opacity(HUDMetrics.lavaStrength) }
    }

    private var playState: some View {
        ZStack {
            if let was = frame.wasPlaying {
                Image(systemName: was ? "pause.fill" : "play.fill").opacity(1 - frame.playSwap)
            }
            Image(systemName: frame.playing ? "pause.fill" : "play.fill")
                .opacity(frame.wasPlaying == nil ? 1 : frame.playSwap)
        }
        .font(.system(size: 13, weight: .semibold))
        .opacity(0.8)
    }
}

/// One song's content: cover, words and progress row, laid out on the card.
private struct SongRow: View {
    let song: SongFace
    let times: SongTimes?
    let ghost: Double?
    let skip: SkipFrame?
    let previousCover: HUDPicture??
    let coverSwap: Double
    let accent: Color
    let still: Bool

    var body: some View {
        let inset = HUDMetrics.cardInset
        let textX = inset + HUDMetrics.cover + HUDMetrics.textGap
        let textWidth = HUDMetrics.textWidth
        ZStack(alignment: .topLeading) {
            CoverView(picture: song.cover, previous: previousCover, coverSwap: coverSwap, bundleID: song.bundleID)
                .offset(x: inset, y: inset)
            Text(song.title.isEmpty ? "Untitled" : song.title)
                .hud(.title)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: textWidth - HUDMetrics.playState - 6, height: 20, alignment: .leading)
                .offset(x: textX, y: HUDMetrics.titleCentre - 10)
            Text(song.artist)
                .hud(.artist)
                .lineLimit(1)
                .truncationMode(.tail)
                .opacity(0.62)
                .frame(width: textWidth, height: 18, alignment: .leading)
                .offset(x: textX, y: HUDMetrics.artistCentre - 9)
            if let times {
                ProgressRow(times: times, ghost: ghost, skip: skip, width: textWidth, accent: accent, still: still)
                    .frame(width: textWidth, height: HUDMetrics.skipHeight)
                    .offset(x: textX, y: HUDMetrics.progressCentre - HUDMetrics.skipHeight / 2)
            }
        }
        .frame(width: HUDMetrics.card.width, height: HUDMetrics.card.height, alignment: .topLeading)
    }
}

/// The elapsed time, the line, and the remaining time, or in its place the skip count while taps come.
private struct ProgressRow: View {
    let times: SongTimes
    let ghost: Double?
    let skip: SkipFrame?
    let width: CGFloat
    let accent: Color
    let still: Bool

    var body: some View {
        let duration = times.duration
        let sample = duration >= 3600 ? "0:00:00" : duration >= 600 ? "00:00" : "0:00"
        let timeWidth = HUDType.time.width(sample)
        let remainingWidth = HUDType.time.width("\u{2212}" + sample)
        let shown = skip?.presence ?? 0
        let slot = Ramp.mix(remainingWidth, skip.map(SkipCount.width) ?? remainingWidth, shown)
        let gap = HUDMetrics.timeGap
        let line = max(width - timeWidth - slot - gap * 2, 20)
        let elapsed = min(times.elapsed, duration)
        HStack(spacing: gap) {
            Text(HUDFormat.clock(elapsed))
                .hud(.time)
                .opacity(0.7)
                .frame(width: timeWidth, alignment: .leading)
            ZStack(alignment: .leading) {
                let played = max(line * times.progress, HUDMetrics.progressHeight)
                let colours = LinearGradient(colors: [accent, .white], startPoint: .leading, endPoint: .trailing)
                Capsule().fill(.white.opacity(0.2))
                // The played part in the cover's colour, glowing.
                Capsule().fill(colours).frame(width: played).blur(radius: 3).opacity(0.8)
                Capsule().fill(colours).frame(width: played)
            }
            .frame(width: line, height: HUDMetrics.progressHeight)
            .overlay(alignment: .leading) {
                // Where a skip on its way lands.
                if let ghost {
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(.white.opacity(0.55))
                        .frame(width: HUDMetrics.ghost.width, height: HUDMetrics.ghost.height)
                        .offset(x: line * ghost - HUDMetrics.ghost.width / 2)
                }
            }
            ZStack(alignment: .trailing) {
                Text("\u{2212}" + HUDFormat.clock(duration - elapsed))
                    .hud(.time)
                    .opacity(0.7 * (1 - Ramp.between(shown, 0, 0.6)))
                if let skip {
                    SkipCount(skip: skip, still: still)
                        .opacity(Ramp.between(skip.presence, 0.3, 1))
                        .scaleEffect(still ? 1 : 1 + CGFloat(skip.bump), anchor: .trailing)
                }
            }
            .frame(width: slot, alignment: .trailing)
        }
        .frame(width: width, alignment: .leading)
    }
}

/// "+20 s" with the skip's glyph, in a small light capsule.
private struct SkipCount: View {
    let skip: SkipFrame
    let still: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: Self.symbol(skip))
                .font(.system(size: 10, weight: .bold))
                .frame(width: 12, height: 12)
            Text(HUDFormat.skip(skip.total))
                .hud(.count)
                .contentTransition(.digits(skip.total, reduceMotion: still))
                .animation(Motion.level.animation(reduceMotion: still), value: skip.total)
        }
        .fixedSize()
        .padding(.horizontal, 8)
        .frame(height: HUDMetrics.skipHeight)
        .background(Capsule().fill(.white.opacity(0.16)))
    }

    static func width(_ skip: SkipFrame) -> CGFloat { 8 + 12 + 4 + HUDType.count.width(HUDFormat.skip(skip.total)) + 8 }

    /// The numbered glyph for one tap's seconds when the system has it ("goforward.10"), else the plain one.
    static func symbol(_ skip: SkipFrame) -> String {
        let direction = skip.forward ? "goforward" : "gobackward"
        let numbered = "\(direction).\(Int(skip.step.rounded()))"
        return NSImage(systemSymbolName: numbered, accessibilityDescription: nil) == nil ? direction : numbered
    }
}

/// One song's content making way for the next: a few points the way the finger went for next and previous, a little
/// rise for a song that changed by itself. What leaves blurs as it fades; what arrives comes into focus.
private struct SongSwap: ViewModifier {
    let change: SongChange
    let swap: Double
    let leaving: Bool
    let still: Bool

    func body(content: Content) -> some View {
        let shift: CGSize =
            switch change {
            case .sideways(let side):
                CGSize(width: HUDMetrics.songSlide * CGFloat(side) * CGFloat(leaving ? swap : swap - 1), height: 0)
            case .rise:
                CGSize(width: 0, height: HUDMetrics.songRise * CGFloat(leaving ? -swap : 1 - swap))
            }
        if leaving {
            content
                .opacity(1 - Ramp.between(swap, 0, 0.5))
                .blur(radius: still ? 0 : 4 * swap)
                .offset(still ? .zero : shift)
        } else {
            content
                .opacity(Ramp.between(swap, 0.2, 0.9))
                .blur(radius: still ? 0 : 2 * (1 - swap))
                .offset(still ? .zero : shift)
        }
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
        let side = HUDMetrics.cover
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                if let previous { art(previous) }
                art(picture).opacity(previous == nil ? 1 : coverSwap)
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: HUDMetrics.coverRadius, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 4, x: 0, y: 2)
            if let bundleID {
                HUDAppIcon(bundleID: bundleID, points: HUDMetrics.badge)
                    .shadow(color: .black.opacity(0.35), radius: 2, x: 0, y: 1)
                    .offset(x: HUDMetrics.badgeOverhang, y: HUDMetrics.badgeOverhang)
            }
        }
        .frame(width: side, height: side)
    }

    @ViewBuilder private func art(_ picture: HUDPicture?) -> some View {
        let side = HUDMetrics.cover
        if let picture {
            Image(decorative: picture.image, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: side, height: side)
        } else {
            ZStack {
                LinearGradient(
                    colors: [Color(white: 0.26), Color(white: 0.14)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
    }
}
