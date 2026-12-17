import EdgewiseCore
import SwiftUI

/// A level on the island: the glyph on the left; above the bar, a small caption (where the sound goes, or what the
/// brightness is doing) and the value; the bar under them following the finger. Pulled past a wall, the pill widens a
/// few points to the right. With the XDR boost on, the bar's fill turns gold past a thin mark at the system's cap.
struct LevelView: View {
    let frame: LevelFrame
    let calm: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var still: Bool { calm || reduceMotion }

    var body: some View {
        let width = HUDMetrics.level.width + HUDMetrics.stretchReach * CGFloat(frame.stretch)
        let barWidth = width - HUDMetrics.levelInset - HUDMetrics.glyph - HUDMetrics.glyphGap - HUDMetrics.levelTrailing
        HStack(spacing: HUDMetrics.glyphGap) {
            glyph.frame(width: HUDMetrics.glyph, height: HUDMetrics.glyph)
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    caption.frame(maxWidth: .infinity, alignment: .leading)
                    value
                }
                .frame(height: 20)
                LevelBar(frame: frame, width: barWidth)
            }
            .frame(width: barWidth)
        }
        .padding(.leading, HUDMetrics.levelInset)
        .frame(width: width, height: HUDMetrics.level.height, alignment: .leading)
        .foregroundStyle(.white)
    }

    // MARK: Glyph

    @ViewBuilder private var glyph: some View {
        let hud = frame.hud
        Group {
            if hud.action == .volume {
                Image(
                    systemName: hud.muted || !hud.available ? "speaker.slash.fill" : "speaker.wave.3.fill",
                    variableValue: hud.muted ? nil : Ramp.unit(hud.level)
                )
                .contentTransition(.symbolEffect(.replace))
                .animation(Motion.swap.animation(reduceMotion: still), value: hud.muted)
            } else {
                Image(systemName: "sun.max.fill")
                    .foregroundStyle(Color.white.mix(with: HUDColor.gold, by: frame.boost))
            }
        }
        .font(.system(size: 16, weight: .semibold))
        .opacity(hud.available ? 1 : 0.45)
    }

    // MARK: Value

    @ViewBuilder private var value: some View {
        let hud = frame.hud
        if !hud.available {
            Text("Unavailable").hud(.unit).opacity(0.6)
        } else if hud.action == .volume {
            if hud.muted {
                Text("Muted").hud(.unit).opacity(0.75)
            } else {
                let level = (Ramp.unit(hud.level) * 100).rounded()
                Text("\(Int(level))")
                    .hud(.number)
                    .contentTransition(.digits(level, reduceMotion: still))
                    .animation(Motion.level.animation(reduceMotion: still), value: level)
            }
        } else if let nits = hud.nits {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(HUDFormat.nits(nits))
                    .hud(.number)
                    .contentTransition(.digits(nits, reduceMotion: still))
                    .animation(Motion.level.animation(reduceMotion: still), value: nits)
                Text("nits").hud(.unit).opacity(0.6)
            }
        } else {
            let percent = (Ramp.unit(hud.level) * 100).rounded()
            Text("\(Int(percent))%")
                .hud(.number)
                .contentTransition(.digits(percent, reduceMotion: still))
                .animation(Motion.level.animation(reduceMotion: still), value: percent)
        }
    }

    // MARK: Caption

    @ViewBuilder private var caption: some View {
        let hud = frame.hud
        if hud.action == .volume {
            // Where the sound goes, always; a new output takes the old one's place.
            ZStack(alignment: .leading) {
                if let previous = frame.previousDevice {
                    DeviceCaption(device: previous)
                        .modifier(CaptionSwap(leaving: true, swap: frame.deviceSwap, still: still))
                }
                if let device = frame.device {
                    DeviceCaption(device: device)
                        .modifier(
                            CaptionSwap(leaving: false, swap: frame.previousDevice == nil ? 1 : frame.deviceSwap, still: still))
                }
            }
        } else if let note = hud.note {
            Text(note).hud(.unit).foregroundStyle(HUDColor.caution).lineLimit(1)
        } else {
            ZStack(alignment: .leading) {
                Text("Brightness").hud(.unit).opacity(0.62 * (1 - frame.boost))
                HStack(spacing: 6) {
                    Text("XDR")
                        .hud(.mark)
                        .foregroundStyle(HUDColor.goldText)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(HUDColor.gold.opacity(0.24)))
                    if let ceiling = hud.ceiling, hud.boost != nil {
                        Text("max \(HUDFormat.nits(ceiling)) nits").hud(.unit).opacity(0.62)
                    }
                }
                .opacity(frame.boost)
            }
            .lineLimit(1)
        }
    }
}

/// The output's kind as a glyph, and its name.
private struct DeviceCaption: View {
    let device: DeviceLabel

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: device.symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 14, height: 14)
            Text(device.name).hud(.unit).lineLimit(1).truncationMode(.tail)
        }
        .opacity(0.68)
    }
}

/// A caption giving way to another: the old one drifts up a little and blurs as it fades, the new one rises into
/// place as it comes into focus.
private struct CaptionSwap: ViewModifier {
    let leaving: Bool
    let swap: Double
    let still: Bool

    func body(content: Content) -> some View {
        let distance: CGFloat = still ? 0 : 4
        if leaving {
            content
                .opacity(1 - Ramp.between(swap, 0, 0.5))
                .blur(radius: still ? 0 : 3 * swap)
                .offset(y: -distance * swap)
        } else {
            content
                .opacity(Ramp.between(swap, 0.25, 1))
                .blur(radius: still ? 0 : 2 * (1 - swap))
                .offset(y: distance * (1 - swap))
        }
    }
}

/// The bar: a faint track, the fill from the left to the level, and a thin mark at a cap. Past the system's cap the
/// boost's fill is gold.
private struct LevelBar: View {
    let frame: LevelFrame
    let width: CGFloat

    var body: some View {
        let hud = frame.hud
        let height = HUDMetrics.barHeight
        let fill = width * CGFloat(frame.fill)
        ZStack(alignment: .leading) {
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.16))
                if hud.available {
                    Rectangle()
                        .fill(.white)
                        .frame(width: fill)
                        .opacity(hud.muted ? 0.35 : 1)
                    if let cap = frame.cap, hud.action == .brightness, frame.boost > 0.001 {
                        let start = width * CGFloat(cap)
                        Rectangle()
                            .fill(
                                LinearGradient(
                                    colors: [HUDColor.goldDeep, HUDColor.goldLight], startPoint: .leading,
                                    endPoint: .trailing)
                            )
                            .frame(width: max(fill - start, 0))
                            .offset(x: start)
                            .opacity(frame.boost)
                    }
                }
            }
            .frame(width: width, height: height)
            .clipShape(Capsule())
            if let cap = frame.cap {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(.white.opacity(0.9))
                    .frame(width: HUDMetrics.tick.width, height: HUDMetrics.tick.height)
                    .offset(x: width * CGFloat(cap) - HUDMetrics.tick.width / 2)
                    .opacity(frame.capOpacity)
            }
        }
        .frame(width: width, height: HUDMetrics.tick.height, alignment: .leading)
        .frame(height: height)
    }
}
