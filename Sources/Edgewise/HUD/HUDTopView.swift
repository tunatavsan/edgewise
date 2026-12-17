import AppKit
import EdgewiseCore
import SwiftUI

/// How a part of the top strip drops in from under the notch: from 70 pt up, grown from a little more than half its
/// width and a third of its height; under Reduce Motion it only fades.
private struct Drop {
    let offset: CGFloat
    let scale: CGSize
    let opacity: Double
    let labelOffset: CGFloat
    let labelOpacity: Double

    init(_ drop: Double, still: Bool) {
        if still {
            offset = 0
            scale = CGSize(width: 1, height: 1)
            opacity = Ramp.unit(drop)
            labelOffset = 0
            labelOpacity = Ramp.unit(drop)
        } else {
            offset = (1 - drop) * -HUDMetrics.dropTravel
            scale = CGSize(
                width: Ramp.mix(HUDMetrics.dropWidth, 1, drop), height: Ramp.mix(HUDMetrics.dropHeight, 1, drop))
            opacity = Ramp.unit(drop * 1.6)
            labelOffset = (1 - drop) * -30
            labelOpacity = Ramp.unit(drop * 2 - 1)
        }
    }
}

/// The label under the strip: the selected layout's (or item's) name, or why nothing can be placed.
private struct StripLabel: View {
    let text: String
    let previous: String?
    let swap: Double
    let caution: Bool
    let centre: CGPoint
    let still: Bool

    var body: some View {
        let now = HUDType.label.width(text)
        let before = previous.map { HUDType.label.width($0) } ?? now
        let width = (Ramp.mix(before, now, previous == nil ? 1 : swap) + HUDMetrics.labelPadding * 2).rounded(.up)
        let size = CGSize(width: width, height: HUDMetrics.label)
        ZStack {
            if let previous {
                Text(previous).hud(.label)
                    .modifier(SwapEffect(role: .leaving, away: swap, distance: still ? 0 : 6))
            }
            Text(text).hud(.label)
                .modifier(SwapEffect(role: .arriving, away: previous == nil ? 0 : 1 - swap, distance: still ? 0 : 6))
        }
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(caution ? HUDColor.caution : .white)
        .frame(width: size.width, height: size.height)
        .clipShape(HUDShape.capsule)
        .hudGlass(.capsule, sample: .at(centre: centre, size: size))
        .position(centre)
    }
}

/// The highlight under the item the finger is on: it glides between slots.
private struct SlotHighlight: View {
    var body: some View {
        RoundedRectangle(cornerRadius: HUDMetrics.slotRadius, style: .continuous)
            .fill(.white.opacity(0.12))
            .overlay {
                RoundedRectangle(cornerRadius: HUDMetrics.slotRadius, style: .continuous)
                    .strokeBorder(.white.opacity(0.3), lineWidth: 0.6)
            }
    }
}

// MARK: - Window placement

/// Window placement from the top edge: three slots under the notch, one mini layout each, the highlight on the one
/// under the finger, and the layout's name below.
struct PlacementView: View {
    let frame: PlacementFrame
    let screen: HUDScreen
    let calm: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let still = calm || reduceMotion
        let size = HUDMetrics.strip
        let rest = screen.strip(width: size.width)
        let drop = Drop(frame.drop, still: still)
        let centre = CGPoint(x: rest.midX, y: rest.midY + drop.offset)
        let labelCentre = CGPoint(
            x: rest.midX, y: rest.maxY + HUDMetrics.labelGap + HUDMetrics.label / 2 + drop.labelOffset)
        ZStack(alignment: .topLeading) {
            strip
                .frame(width: size.width, height: size.height)
                .hudGlass(
                    HUDShape(radius: HUDMetrics.stripRadius), sample: .at(centre: centre, size: size, scale: drop.scale))
                .scaleEffect(x: drop.scale.width, y: drop.scale.height)
                .opacity(drop.opacity)
                .position(centre)
            StripLabel(
                text: frame.label, previous: frame.previousLabel, swap: frame.labelSwap, caution: frame.failed,
                centre: labelCentre, still: still
            )
            .opacity(drop.labelOpacity)
        }
    }

    private var strip: some View {
        let slots = frame.layouts.count
        let inner = HUDMetrics.strip.width - HUDMetrics.stripPadding * 2
        let spacing = slots > 1 ? (inner - HUDMetrics.slot.width * CGFloat(slots)) / CGFloat(slots - 1) : 0
        let pitch = HUDMetrics.slot.width + spacing
        return ZStack(alignment: .leading) {
            SlotHighlight()
                .frame(width: HUDMetrics.slot.width, height: HUDMetrics.slot.height)
                .offset(x: HUDMetrics.stripPadding + pitch * CGFloat(frame.highlight))
                .opacity(frame.failed ? 0.4 : 1)
            HStack(spacing: spacing) {
                ForEach(Array(frame.layouts.enumerated()), id: \.offset) { index, layout in
                    let near = 1 - min(abs(frame.highlight - Double(index)), 1)
                    MiniLayout(layout: layout, light: frame.failed ? 0.3 : near)
                        .frame(width: HUDMetrics.slot.width, height: HUDMetrics.slot.height)
                }
            }
            .padding(.horizontal, HUDMetrics.stripPadding)
        }
    }
}

/// A screen in miniature with the window's part of it filled.
private struct MiniLayout: View {
    let layout: PlacementHUD.Layout
    /// 0 for a slot away from the finger, 1 under it.
    let light: Double

    var body: some View {
        let colour = Color.white.opacity(Ramp.mix(0.55, 1, light))
        let size = HUDMetrics.mini
        let border: CGFloat = 1.6
        let inner = CGSize(width: size.width - border * 2, height: size.height - border * 2)
        let half = (inner.width - 4) / 2 - 0.5
        let bar: (x: CGFloat, width: CGFloat) =
            switch layout {
            case .leftHalf: (2, half)
            case .fill: (2, inner.width - 4)
            case .rightHalf: (inner.width - 2 - half, half)
            // The island HUD (wave 6) draws every slot from its target; until then the others show as a full window.
            default: (2, inner.width - 4)
            }
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: HUDMetrics.miniRadius, style: .continuous)
                .strokeBorder(colour, lineWidth: border)
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(colour)
                .frame(width: bar.width, height: inner.height - 4)
                .offset(x: border + bar.x, y: border + 2)
        }
        .frame(width: size.width, height: size.height)
    }
}

/// Where the window will land, drawn on the screen itself under everything else of the HUD.
struct PlacementPreview: View {
    let frame: PlacementFrame
    let screen: HUDScreen
    let calm: Bool

    var body: some View {
        if let target = frame.preview {
            let rect = screen.local(target).insetBy(dx: 8, dy: 8)
            let shape = RoundedRectangle(cornerRadius: HUDMetrics.previewRadius, style: .continuous)
            let shown = frame.previewFade * (calm ? Ramp.unit(frame.drop) : Ramp.between(frame.drop, 0.3, 0.8))
            ZStack {
                shape.fill(HUDColor.previewFill.opacity(0.16))
                // A soft light just inside the edge, then the edge itself.
                shape.inset(by: 1).strokeBorder(.white.opacity(0.05), lineWidth: 22)
                shape.inset(by: 1).strokeBorder(.white.opacity(0.06), lineWidth: 8)
                shape.strokeBorder(.white.opacity(0.7), lineWidth: 1.5)
            }
            .background { HUDShadow(shape: HUDShape(radius: HUDMetrics.previewRadius), strength: 0.55) }
            .frame(width: rect.width, height: rect.height)
            .opacity(shown)
            .position(x: rect.midX, y: rect.midY)
        }
    }
}

// MARK: - Switcher

/// The top-edge switcher (apps, tabs, sound outputs) in the same strip: a tile per item, the highlight on the one
/// under the finger, its name below. More items than fit scroll so the highlight stays in view.
struct ScrubView: View {
    let frame: ScrubFrame
    let screen: HUDScreen
    let calm: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let still = calm || reduceMotion
        let count = frame.items.count
        let shown = min(count, HUDMetrics.tilesInView)
        let pitch = HUDMetrics.tile.width + HUDMetrics.tileSpacing
        let width = CGFloat(shown) * pitch - HUDMetrics.tileSpacing + 24
        let size = CGSize(width: width, height: HUDMetrics.strip.height)
        let rest = screen.strip(width: width)
        let drop = Drop(frame.drop, still: still)
        let centre = CGPoint(x: rest.midX, y: rest.midY + drop.offset)
        let labelCentre = CGPoint(
            x: rest.midX, y: rest.maxY + HUDMetrics.labelGap + HUDMetrics.label / 2 + drop.labelOffset)
        let first = min(max(frame.highlight - Double(shown - 1) / 2, 0), Double(count - shown))
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .leading) {
                SlotHighlight()
                    .frame(width: HUDMetrics.tile.width, height: HUDMetrics.tile.height)
                    .offset(x: 12 + pitch * CGFloat(frame.highlight - first))
                HStack(spacing: HUDMetrics.tileSpacing) {
                    ForEach(Array(frame.items.enumerated()), id: \.offset) { index, item in
                        let near = 1 - min(abs(frame.highlight - Double(index)), 1)
                        Tile(item: item)
                            .frame(width: HUDMetrics.tile.width, height: HUDMetrics.tile.height)
                            .opacity(Ramp.mix(0.6, 1, near))
                            .scaleEffect(index == frame.selected && !still ? 1 + 0.1 * frame.pick : 1)
                    }
                }
                .offset(x: 12 - pitch * CGFloat(first))
            }
            .frame(width: size.width, height: size.height, alignment: .leading)
            .mask {
                // Items scrolled past the ends fade out.
                LinearGradient(
                    stops: count > shown
                        ? [.init(color: .clear, location: 0), .init(color: .black, location: 0.06),
                            .init(color: .black, location: 0.94), .init(color: .clear, location: 1)]
                        : [.init(color: .black, location: 0), .init(color: .black, location: 1)],
                    startPoint: .leading, endPoint: .trailing)
            }
            .hudGlass(HUDShape(radius: HUDMetrics.stripRadius), sample: .at(centre: centre, size: size, scale: drop.scale))
            .scaleEffect(x: drop.scale.width, y: drop.scale.height)
            .opacity(drop.opacity)
            .position(centre)
            StripLabel(text: frame.label, previous: nil, swap: 1, caution: false, centre: labelCentre, still: still)
                .opacity(drop.labelOpacity)
        }
    }
}

private struct Tile: View {
    let item: ScrubHUD.Item

    var body: some View {
        if item.isApp {
            HUDAppIcon(bundleID: item.id, points: HUDMetrics.tileIcon + 6)
        } else if let symbol = item.symbol {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(.white)
        } else {
            Text(item.title.prefix(1).uppercased())
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: HUDMetrics.tileIcon, height: HUDMetrics.tileIcon)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.14)))
        }
    }
}

// MARK: - Toast

/// A brief confirmation: in the top corner whose double tap caused it, otherwise above the Dock (above the card when
/// one is up). It pops out of its corner and leaves by shrinking back into it.
struct ToastView: View {
    let frame: ToastFrame
    let screen: HUDScreen
    /// The card's top edge while a card is up, so a toast at the bottom stands above it.
    let cardTop: CGFloat?
    let calm: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let still = calm || reduceMotion
        let toast = frame.toast
        let detail = toast.failure
        let height = detail == nil ? HUDMetrics.toastHeight : HUDMetrics.toastDetailHeight
        let text = max(HUDType.toast.width(toast.title), detail.map { HUDType.detail.width($0) } ?? 0)
        let width = min((14 + 22 + 10 + text + 18).rounded(.up), HUDMetrics.toastMaxWidth)
        let size = CGSize(width: width, height: height)
        let place = placement(size: size)
        let grown = still ? 1 : 0.4 + 0.6 * frame.presence
        let centre = CGPoint(x: place.rect.midX, y: place.rect.midY)
        HStack(spacing: 10) {
            Image(systemName: toast.symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(frame.caution ? HUDColor.caution : .white)
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(toast.title).hud(.toast).opacity(detail == nil ? 1 : 0.62)
                if let detail { Text(detail).hud(.detail).foregroundStyle(HUDColor.caution) }
            }
            .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.leading, 14)
        .padding(.trailing, 18)
        .frame(width: size.width, height: size.height, alignment: .leading)
        .clipShape(HUDShape.capsule)
        .hudGlass(
            .capsule, sample: .at(centre: centre, size: size, scale: CGSize(width: grown, height: grown), anchor: place.anchor)
        )
        .scaleEffect(grown, anchor: place.anchor)
        .opacity(Ramp.unit(frame.presence / 0.5))
        .position(centre)
    }

    private func placement(size: CGSize) -> (rect: CGRect, anchor: UnitPoint) {
        let top = screen.top + HUDMetrics.toastBelowBar
        switch frame.toast.corner {
        case .topLeft:
            return (
                CGRect(x: screen.leftEdge + HUDMetrics.toastCornerInset, y: top, width: size.width, height: size.height),
                .topLeading
            )
        case .topRight:
            return (
                CGRect(
                    x: screen.rightEdge - HUDMetrics.toastCornerInset - size.width, y: top, width: size.width,
                    height: size.height), .topTrailing
            )
        case nil:
            let bottom = (cardTop.map { $0 - HUDMetrics.toastGap }) ?? (screen.bottom - HUDMetrics.aboveDock)
            return (
                CGRect(
                    x: (screen.size.width / 2 - size.width / 2).rounded(), y: bottom - size.height, width: size.width,
                    height: size.height), .bottom
            )
        }
    }
}
