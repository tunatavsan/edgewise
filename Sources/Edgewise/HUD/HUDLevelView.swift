import EdgewiseCore
import SwiftUI

/// A level at its screen edge: a tall glass capsule whose fill rises from the bottom, its glyph at the top, and beside
/// it a small glass tag riding with the fill's tip that says the number and where it goes (the output for volume,
/// nits and the boost for brightness).
struct LevelView: View {
    let frame: LevelFrame
    let screen: HUDScreen
    let calm: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let geometry = LevelGeometry(frame: frame, screen: screen, calm: calm)
        ZStack(alignment: .topLeading) {
            capsule(geometry)
                .frame(width: geometry.capsule.width, height: geometry.capsule.height)
                .hudGlass(.capsule, sample: GlassSample(rect: geometry.capsule))
                .opacity(geometry.capsuleOpacity)
                .position(x: geometry.capsule.midX, y: geometry.capsule.midY)
            tag(geometry)
                .frame(width: geometry.tag.width, height: geometry.tag.height)
                .clipShape(HUDShape.capsule)
                .hudGlass(.capsule, sample: GlassSample(rect: geometry.tag))
                .opacity(geometry.tagOpacity)
                .position(x: geometry.tag.midX, y: geometry.tag.midY)
        }
    }

    // MARK: Capsule

    private func capsule(_ geometry: LevelGeometry) -> some View {
        let hud = frame.hud
        let trackWidth = geometry.capsule.width - HUDMetrics.trackSide * 2
        return ZStack(alignment: .top) {
            glyph
                .frame(width: HUDMetrics.glyph, height: HUDMetrics.glyph)
                .padding(.top, HUDMetrics.glyphTop)
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: HUDMetrics.trackRadius, style: .continuous)
                    .fill(.white.opacity(0.12))
                if hud.available {
                    fill.frame(height: geometry.trackHeight * frame.fill)
                }
                if let cap = frame.cap {
                    Rectangle()
                        .fill(.white.opacity(0.9))
                        .frame(height: 2)
                        .offset(y: -geometry.trackHeight * cap + 1)
                        .opacity(frame.capOpacity)
                }
            }
            .frame(width: trackWidth, height: geometry.trackHeight)
            .clipShape(RoundedRectangle(cornerRadius: HUDMetrics.trackRadius, style: .continuous))
            .padding(.top, HUDMetrics.trackTop)
        }
        .frame(width: geometry.capsule.width, height: geometry.capsule.height, alignment: .top)
    }

    /// White light, turning gold as the boost comes on; dimmed while muted.
    private var fill: some View {
        let gold = Ramp.unit(frame.boost)
        return ZStack {
            // A soft light around the fill, seen in the empty track above its tip.
            RoundedRectangle(cornerRadius: HUDMetrics.trackRadius, style: .continuous)
                .fill(LinearGradient(colors: [.white, .white.opacity(0.9)], startPoint: .top, endPoint: .bottom))
                .shadow(color: .white.opacity(0.4 * (1 - gold)), radius: 7)
                .shadow(color: Color(red: 1, green: 190 / 255, blue: 90 / 255).opacity(0.75 * gold), radius: 11)
            RoundedRectangle(cornerRadius: HUDMetrics.trackRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: HUDColor.goldLight, location: 0), .init(color: HUDColor.goldDeep, location: 0.38),
                            .init(color: .white, location: 1),
                        ], startPoint: .top, endPoint: .bottom)
                )
                .opacity(gold)
        }
        .opacity(frame.hud.muted ? 0.32 : 1)
    }

    @ViewBuilder private var glyph: some View {
        let hud = frame.hud
        Group {
            if hud.action == .volume {
                Image(
                    systemName: hud.muted || !hud.available ? "speaker.slash.fill" : "speaker.wave.3.fill",
                    variableValue: hud.muted ? nil : Ramp.unit(hud.level))
                    .contentTransition(.symbolEffect(.replace))
                    .animation(Motion.swap.animation(reduceMotion: reduceMotion || calm), value: hud.muted)
            } else {
                Image(systemName: "sun.max.fill")
            }
        }
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(.white.opacity(hud.available ? 1 : 0.45))
    }

    // MARK: Tag

    private func tag(_ geometry: LevelGeometry) -> some View {
        let hud = frame.hud
        let still = reduceMotion || calm
        return HStack(spacing: HUDMetrics.tagSpacing) {
            if !hud.available {
                Text("Unavailable").hud(.unit).opacity(0.8)
            } else if hud.action == .volume {
                if hud.muted {
                    Text("Muted").hud(.number).transition(.swap(reduceMotion: still))
                } else {
                    Text(geometry.number)
                        .hud(.number)
                        .contentTransition(.digits(geometry.value, reduceMotion: still))
                        .animation(Motion.level.animation(reduceMotion: still), value: geometry.value)
                }
                if frame.device != nil || frame.previousDevice != nil { device(geometry) }
            } else {
                if frame.boost > 0.01 {
                    Circle()
                        .fill(HUDColor.gold)
                        .frame(width: 7, height: 7)
                        .shadow(color: HUDColor.gold.opacity(0.9), radius: 4)
                        .opacity(Ramp.unit(frame.boost))
                }
                Text(geometry.number)
                    .hud(.number)
                    .contentTransition(.digits(geometry.value, reduceMotion: still))
                    .animation(Motion.level.animation(reduceMotion: still), value: geometry.value)
                if hud.nits != nil { Text("nits").hud(.unit).opacity(0.72) }
                if frame.boost > 0.01 {
                    Text("XDR")
                        .hud(.badge)
                        .foregroundStyle(HUDColor.goldText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color(red: 1, green: 200 / 255, blue: 110 / 255).opacity(0.22)))
                        .modifier(PopEffect(landed: frame.boost, moves: !still))
                }
                if let ceiling = hud.ceiling, hud.boost != nil {
                    Text("max \(HUDFormat.nits(ceiling))").hud(.unit).opacity(0.72)
                }
                if let note = hud.note {
                    Text(note).hud(.unit).foregroundStyle(HUDColor.caution)
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(.white)
        .frame(width: geometry.tag.width, height: geometry.tag.height)
    }

    /// The output: its kind's glyph and its name. A new output takes the old one's place with the shared swap.
    private func device(_ geometry: LevelGeometry) -> some View {
        let distance: CGFloat = calm || reduceMotion ? 0 : 8
        return ZStack(alignment: .leading) {
            if let previous = frame.previousDevice {
                DeviceTag(device: previous)
                    .modifier(SwapEffect(role: .leaving, away: frame.deviceSwap, distance: distance))
            }
            if let device = frame.device {
                DeviceTag(device: device)
                    .modifier(
                        SwapEffect(
                            role: .arriving, away: frame.previousDevice == nil ? 0 : 1 - frame.deviceSwap,
                            distance: distance))
            }
        }
        .frame(width: geometry.deviceWidth, alignment: .leading)
    }
}

private struct DeviceTag: View {
    let device: DeviceLabel

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: device.symbol)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 16, height: 16)
            Text(device.name).hud(.unit)
        }
        .opacity(0.72)
        .fixedSize()
    }

    nonisolated static func width(_ device: DeviceLabel) -> CGFloat { 16 + 6 + HUDType.unit.width(device.name) }
}

/// Where the capsule and its tag stand in this frame.
struct LevelGeometry {
    let capsule: CGRect
    let tag: CGRect
    let trackHeight: CGFloat
    let capsuleOpacity: Double
    let tagOpacity: Double
    /// The value the tag shows, and how it is written.
    let value: Double
    let number: String
    let deviceWidth: CGFloat

    init(frame: LevelFrame, screen: HUDScreen, calm: Bool) {
        let hud = frame.hud
        let rest = screen.capsule(on: frame.side)
        let presence = frame.presence
        let shift = calm ? 0 : (1 - presence) * HUDMetrics.edgeTravel * frame.side.outward
        // The pull: longer toward the wall, a little thinner, the bottom where it was.
        let stretch = calm ? max(frame.stretch, 0) : frame.stretch
        let reach = HUDMetrics.stretchReach * stretch
        let width = HUDMetrics.capsule.width - HUDMetrics.stretchThinning * max(stretch, 0)
        let height = HUDMetrics.capsule.height + reach
        capsule = CGRect(x: rest.midX - width / 2 + shift, y: rest.maxY - height, width: width, height: height)
        trackHeight = HUDMetrics.trackHeight + reach
        capsuleOpacity = calm ? Ramp.unit(presence) : 1
        tagOpacity = calm ? Ramp.unit(presence) : Ramp.unit(presence * 1.4 - 0.2)

        if hud.action == .volume {
            value = (Ramp.unit(hud.level) * 100).rounded()
            number = "\(Int(value))"
        } else if let nits = hud.nits {
            value = nits
            number = HUDFormat.nits(nits)
        } else {
            value = (Ramp.unit(hud.level) * 100).rounded()
            number = "\(Int(value))%"
        }

        // The tag's width from its parts, so it can grow and shrink smoothly as parts come and go.
        let spacing = HUDMetrics.tagSpacing
        var parts: [(width: CGFloat, share: Double)] = []
        var devices: CGFloat = 0
        if !hud.available {
            parts.append((HUDType.unit.width("Unavailable"), 1))
        } else if hud.action == .volume {
            parts.append((HUDType.number.width(hud.muted ? "Muted" : number), 1))
            let now = frame.device.map(DeviceTag.width) ?? 0
            let before = frame.previousDevice.map(DeviceTag.width) ?? now
            devices = Ramp.mix(before, now, frame.previousDevice == nil ? 1 : frame.deviceSwap)
            if devices > 0 { parts.append((devices, 1)) }
        } else {
            let boost = Ramp.unit(frame.boost)
            parts.append((7, boost))
            parts.append((HUDType.number.width(number), 1))
            if hud.nits != nil { parts.append((HUDType.unit.width("nits"), 1)) }
            parts.append((HUDType.badge.width("XDR") + 12, boost))
            if let ceiling = hud.ceiling, hud.boost != nil {
                parts.append((HUDType.unit.width("max \(HUDFormat.nits(ceiling))"), 1))
            }
            if let note = hud.note { parts.append((HUDType.unit.width(note), 1)) }
        }
        deviceWidth = devices
        var content: CGFloat = 0
        var shown = 0.0
        for part in parts where part.share > 0 {
            content += part.width * CGFloat(part.share) + (shown > 0 ? spacing * CGFloat(part.share) : 0)
            shown += part.share
        }
        let tagWidth = (content + HUDMetrics.tagPadding * 2).rounded(.up)
        let tagHeight = HUDMetrics.tagHeight
        let tip = capsule.minY + HUDMetrics.trackTop + trackHeight * (1 - frame.fill)
        let travel = shift * HUDMetrics.tagTravelShare
        let x =
            frame.side == .right
            ? rest.minX - HUDMetrics.tagGap - tagWidth + travel : rest.maxX + HUDMetrics.tagGap + travel
        tag = CGRect(x: x, y: tip - tagHeight / 2, width: tagWidth, height: tagHeight)
    }
}
