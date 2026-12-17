import EdgewiseCore
import SwiftUI

/// A level on the island, laid out on the capsule's own geometry: the glyph and the value each sit at the centre of
/// one of the capsule's round ends (half its height in from the edge), so they mirror each other; between them, exactly
/// in the middle, a small caption (where the sound goes, or what the brightness is doing) over the bar that follows
/// the finger. All three are centred on the capsule's middle line. The value is set half again as large as the
/// caption. Pulled past a wall, the pill widens a few points to the right and the value goes with its end.
///
/// The bar is lit, softly: its fill runs through the level's colours (soft blue for sound, amber for brightness) to a
/// paler end, with a faint haze of the same colours under it. With the XDR boost on, the full bar is filled a second
/// time in flame. Muted or unavailable, the light goes out.
struct LevelView: View {
    let frame: LevelFrame
    let calm: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var still: Bool { calm || reduceMotion }

    var body: some View {
        let width = HUDMetrics.level.width + HUDMetrics.stretchReach * CGFloat(frame.stretch)
        let height = HUDMetrics.level.height
        let slot = HUDMetrics.levelSlot
        // The round ends' centres, half the height in from each edge.
        let end = height / 2
        let barWidth = width - 2 * (end + slot / 2 + HUDMetrics.levelGap)
        let palette = LevelPalette(frame)
        ZStack {
            glyph(palette)
                .frame(width: slot, height: slot)
                .position(x: end, y: height / 2)
            VStack(spacing: HUDMetrics.captionGap) {
                caption
                    .frame(width: barWidth, height: HUDMetrics.captionHeight)
                LevelBar(frame: frame, width: barWidth, palette: palette)
            }
            .position(x: width / 2, y: height / 2)
            value
                .lineLimit(1)
                // "1 200" is wider than "62": a long number shrinks a little to stay inside its end.
                .minimumScaleFactor(0.78)
                .frame(width: slot, height: slot)
                .position(x: width - end, y: height / 2)
        }
        .frame(width: width, height: height)
        .foregroundStyle(.white)
        .background { LevelWash(palette: palette) }
    }

    // MARK: Glyph

    @ViewBuilder private func glyph(_ palette: LevelPalette) -> some View {
        let hud = frame.hud
        Group {
            if hud.action == .volume {
                Image(
                    systemName: hud.muted || !hud.available ? "speaker.slash.fill" : "speaker.wave.3.fill",
                    variableValue: hud.muted ? nil : Ramp.unit(frame.level)
                )
                .contentTransition(.symbolEffect(.replace))
                .animation(Motion.swap.animation(reduceMotion: still), value: hud.muted)
            } else {
                Image(systemName: "sun.max.fill")
            }
        }
        .font(.system(size: HUDType.number.size, weight: .semibold))
        .foregroundStyle(
            LinearGradient(colors: [.white, palette.tip], startPoint: .top, endPoint: .bottom)
        )
        .opacity(hud.available ? 1 : 0.45)
    }

    // MARK: Value

    @ViewBuilder private var value: some View {
        let hud = frame.hud
        if !hud.available {
            Text("–").hud(.number).opacity(0.5)
        } else if hud.action == .volume {
            if hud.muted {
                Text("Muted").hud(.unit).opacity(0.75)
            } else {
                let level = (Ramp.unit(frame.level) * 100).rounded()
                Text("\(Int(level))")
                    .hud(.number)
                    .contentTransition(.digits(level, reduceMotion: still))
                    .animation(Motion.level.animation(reduceMotion: still), value: level)
            }
        } else if let nits = hud.nits {
            VStack(spacing: -2) {
                Text(HUDFormat.nits(nits))
                    .hud(.number)
                    .contentTransition(.digits(nits, reduceMotion: still))
                    .animation(Motion.level.animation(reduceMotion: still), value: nits)
                Text("nits").hud(.mark).opacity(0.55)
            }
        } else {
            let percent = (Ramp.unit(frame.level) * 100).rounded()
            Text("\(Int(percent))%")
                .hud(.number)
                .contentTransition(.digits(percent, reduceMotion: still))
                .animation(Motion.level.animation(reduceMotion: still), value: percent)
        }
    }

    // MARK: Caption

    @ViewBuilder private var caption: some View {
        let hud = frame.hud
        if !hud.available {
            Text("Unavailable").hud(.unit).opacity(0.6)
        } else if hud.action == .volume {
            // Where the sound goes, always; a new output takes the old one's place.
            ZStack {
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
            ZStack {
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

/// The level's light: its colours from the deep end of the fill to the white-hot tip, the glow it throws, and how
/// bright it is (0 when muted or unavailable). Sound is a soft blue, brightness amber; the boost's own fill burns in
/// flame and the glow turns to it.
struct LevelPalette {
    var deep: Color
    var mid: Color
    var tip: Color
    var glow: Color
    /// 0…1: how strongly the bar is lit.
    var light: Double
    /// 0…1: how far the fill reaches, for the glow's size.
    var reach: Double

    init(_ frame: LevelFrame) {
        let hud = frame.hud
        if hud.action == .volume {
            deep = HUDColor.soundDeep
            mid = HUDColor.soundMid
            tip = HUDColor.soundTip
            glow = HUDColor.soundGlow
        } else {
            deep = HUDColor.sunDeep
            mid = HUDColor.sunMid
            tip = HUDColor.sunTip
            glow = HUDColor.sunGlow.mix(with: HUDColor.flameGlow, by: frame.boost)
        }
        light = hud.available && !hud.muted ? 1 : 0
        reach = max(frame.fill, frame.boostFill * frame.boost)
    }

    /// The boost's flame.
    static let flame = (deep: HUDColor.flameDeep, mid: HUDColor.flameMid, tip: HUDColor.flameTip, glow: HUDColor.flameGlow)
}

/// A faint wash of the level's colour rising from the island's bottom edge, stronger the higher the level.
private struct LevelWash: View {
    let palette: LevelPalette

    var body: some View {
        LinearGradient(
            stops: [
                .init(color: palette.glow.opacity(0.16 * palette.light * (0.35 + 0.65 * palette.reach)), location: 0),
                .init(color: palette.glow.opacity(0), location: 0.7),
            ], startPoint: .bottom, endPoint: .top
        )
        .allowsHitTesting(false)
    }
}

/// The bar: a faint track; the fill through the level's colours to a paler end, a faint haze of them under it and a
/// little light in the glass around the end (no spot or disc: a hard round light read as cheap); a thin mark at a
/// headphone limit. With the XDR boost on, the bar stays full and the boost
/// fills it a second time from the left, in flame, carrying the tip's light with it.
private struct LevelBar: View {
    let frame: LevelFrame
    let width: CGFloat
    let palette: LevelPalette

    var body: some View {
        let hud = frame.hud
        let height = HUDMetrics.barHeight
        let boost = hud.action == .brightness ? frame.boost : 0
        let normal = Run(width: width * CGFloat(frame.fill), height: height)
        let flame = Run(width: width * CGFloat(frame.boostFill), height: height)
        let lit = palette.light
        ZStack(alignment: .leading) {
            TipGlow(colour: palette.glow, at: normal.shown, height: height)
                .opacity(lit * normal.presence * (0.4 + 0.6 * frame.fill) * (1 - boost))
            TipGlow(colour: LevelPalette.flame.glow, at: flame.shown, height: height)
                .opacity(lit * flame.presence * boost)
            Capsule()
                .fill(.white.opacity(0.13))
                .frame(width: width, height: height)
            if hud.available {
                // Under the boost's flame the normal fill stays as a dim amber track, its pale end gone.
                let colours = (palette.deep, palette.mid, palette.tip.mix(with: palette.mid, by: boost))
                if lit > 0 {
                    Bloom(colours: colours, run: normal).opacity(HUDMetrics.bloomStrength * normal.presence * (1 - 0.5 * boost))
                }
                Capsule()
                    .fill(lit > 0 ? AnyShapeStyle(normal.gradient(colours)) : AnyShapeStyle(.white.opacity(0.32)))
                    .frame(width: normal.shown, height: height)
                    .opacity(normal.presence * (1 - 0.55 * boost))
                if boost > 0.001, lit > 0 {
                    let fire = (LevelPalette.flame.deep, LevelPalette.flame.mid, LevelPalette.flame.tip)
                    Bloom(colours: fire, run: flame).opacity(HUDMetrics.bloomStrength * boost * flame.presence)
                    Capsule()
                        .fill(flame.gradient(fire))
                        .frame(width: flame.shown, height: height)
                        .opacity(boost * flame.presence)
                }
            }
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

    /// One fill along the bar. Shorter than the bar's own height, it shrinks into a dot and fades rather than
    /// squashing.
    private struct Run {
        let shown: CGFloat
        let presence: Double

        init(width: CGFloat, height: CGFloat) {
            shown = max(width, height)
            presence = Double(min(max(width, 0) / height, 1))
        }

        /// Its colours along its own length: deep at the start, the middle colour most of the way, paler over the
        /// last few points.
        func gradient(_ colours: (Color, Color, Color)) -> LinearGradient {
            let tipStart = Double(max(0, 1 - HUDMetrics.tipLength / max(shown, 1)))
            return LinearGradient(
                stops: [
                    .init(color: colours.0, location: 0), .init(color: colours.1, location: tipStart),
                    .init(color: colours.2, location: 1),
                ], startPoint: .leading, endPoint: .trailing)
        }
    }

    /// The fill's colours, blurred, under it.
    private struct Bloom: View {
        let colours: (Color, Color, Color)
        let run: Run

        var body: some View {
            Capsule()
                .fill(run.gradient(colours))
                .frame(width: run.shown, height: HUDMetrics.barHeight)
                .blur(radius: HUDMetrics.bloom)
        }
    }

    /// The light a tip throws into the glass: an ellipse much wider than tall, centred on the tip.
    private struct TipGlow: View {
        let colour: Color
        let at: CGFloat
        let height: CGFloat

        var body: some View {
            Ellipse()
                .fill(
                    EllipticalGradient(
                        colors: [colour.opacity(0.22), colour.opacity(0.07), colour.opacity(0)], center: .center,
                        startRadiusFraction: 0, endRadiusFraction: 0.5)
                )
                .frame(width: HUDMetrics.tipGlow.width, height: HUDMetrics.tipGlow.height)
                .offset(x: at - HUDMetrics.tipGlow.width / 2 - height / 2)
        }
    }
}
