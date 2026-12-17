import AppKit
import EdgewiseCore
import SwiftUI

// MARK: - Window placement

/// Window placement on the island: one slot per layout the engine offers, each a screen in miniature with the window's
/// part filled, drawn from where that layout puts the window; the highlight glides under the finger, and the layout's
/// name (or why nothing can be placed, in amber) is below.
struct PlacementView: View {
    let frame: PlacementFrame
    let calm: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let still = calm || reduceMotion
        let count = frame.layouts.count
        let pitch = HUDMetrics.slotPitch
        let slot = HUDMetrics.slot
        let row = CGFloat(count) * pitch - (pitch - slot.width)
        VStack(spacing: 0) {
            ZStack(alignment: .leading) {
                SlotHighlight(radius: HUDMetrics.slotRadius)
                    .frame(width: slot.width, height: slot.height)
                    .offset(x: pitch * CGFloat(frame.highlight))
                    .opacity(frame.failed ? 0.35 : 1)
                HStack(spacing: pitch - slot.width) {
                    ForEach(0..<count, id: \.self) { index in
                        let near = 1 - min(abs(frame.highlight - Double(index)), 1)
                        MiniScreen(
                            window: index < frame.pictures.count ? frame.pictures[index] : .zero,
                            aspect: frame.screenAspect, restore: frame.layouts[index] == .restore,
                            light: frame.failed ? 0 : near, dimmed: frame.failed
                        )
                        .frame(width: slot.width, height: slot.height)
                    }
                }
            }
            .frame(width: row, height: slot.height, alignment: .leading)
            .padding(.top, HUDMetrics.slotCentre - slot.height / 2)
            StripLabel(
                text: frame.label, previous: frame.previousLabel, swap: frame.labelSwap, caution: frame.failed,
                still: still
            )
            .frame(width: frame.width - HUDMetrics.stripPadding * 2, height: 18)
            .padding(.top, HUDMetrics.labelCentre - 9 - (HUDMetrics.slotCentre + slot.height / 2))
            Spacer(minLength: 0)
        }
        .frame(width: frame.width, height: HUDMetrics.stripHeight)
        .foregroundStyle(.white)
    }
}

/// A screen in miniature, its outline, and the window's part of it filled. The restore slot dims its window and
/// carries the restore glyph.
private struct MiniScreen: View {
    /// The window within the screen, in unit coordinates (y down).
    let window: CGRect
    let aspect: CGFloat
    let restore: Bool
    /// 0 for a slot away from the finger, 1 under it.
    let light: Double
    let dimmed: Bool

    var body: some View {
        let width = HUDMetrics.miniWidth
        let height = min(max((width / aspect).rounded(), 16), 26)
        let border: CGFloat = 1.1
        let gap: CGFloat = 1.6
        let inner = CGSize(width: width - (border + gap) * 2, height: height - (border + gap) * 2)
        let part = CGRect(
            x: border + gap + window.minX * inner.width, y: border + gap + window.minY * inner.height,
            width: max(window.width * inner.width, 2), height: max(window.height * inner.height, 2))
        let edge = Ramp.mix(0.42, 0.95, light) * (dimmed ? 0.6 : 1)
        let fill = Ramp.mix(0.34, 0.92, light) * (dimmed ? 0.6 : 1) * (restore ? 0.45 : 1)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: HUDMetrics.miniRadius, style: .continuous)
                .strokeBorder(.white.opacity(edge), lineWidth: border)
            RoundedRectangle(cornerRadius: 1.8, style: .continuous)
                .fill(.white.opacity(fill))
                .frame(width: part.width, height: part.height)
                .offset(x: part.minX, y: part.minY)
            if restore {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.white.opacity(Ramp.mix(0.7, 1, light)))
                    .shadow(color: .black.opacity(0.45), radius: 1.5)
                    .frame(width: width, height: height)
            }
        }
        .frame(width: width, height: height)
    }
}

/// Where the window will land, drawn on the screen itself, under the island: a thin edge and a faint fill.
struct PlacementOutline: View {
    let frame: OutlineFrame
    let screen: HUDScreen

    var body: some View {
        let rect = screen.local(frame.rect).insetBy(dx: HUDMetrics.outlineInset, dy: HUDMetrics.outlineInset)
        let shape = RoundedRectangle(cornerRadius: HUDMetrics.outlineRadius, style: .continuous)
        ZStack {
            shape.fill(.white.opacity(0.06))
            // A soft light just inside the edge, then the edge itself: a light line with a dark one just outside it,
            // so the outline reads over a light window as well as a dark wallpaper.
            shape.strokeBorder(.white.opacity(0.07), lineWidth: 6)
            shape.inset(by: -1).strokeBorder(.black.opacity(0.22), lineWidth: 1)
            shape.strokeBorder(.white.opacity(0.6), lineWidth: 1)
        }
        .frame(width: max(rect.width, 0), height: max(rect.height, 0))
        .position(x: rect.midX, y: rect.midY)
        .opacity(frame.opacity)
    }
}

extension PlacementHUD.Layout {
    /// Where this layout puts a window, as shares of the screen (y down), for a slot whose target the engine did not
    /// send (nothing can be placed). `restore` has no place of its own: a smaller window off centre.
    var unitRect: CGRect {
        let third = 1.0 / 3
        return switch self {
        case .leftHalf: CGRect(x: 0, y: 0, width: 0.5, height: 1)
        case .fill: CGRect(x: 0, y: 0, width: 1, height: 1)
        case .rightHalf: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .leftThird: CGRect(x: 0, y: 0, width: third, height: 1)
        case .centerThird: CGRect(x: third, y: 0, width: third, height: 1)
        case .rightThird: CGRect(x: 2 * third, y: 0, width: third, height: 1)
        case .leftTwoThirds: CGRect(x: 0, y: 0, width: 2 * third, height: 1)
        case .rightTwoThirds: CGRect(x: third, y: 0, width: 2 * third, height: 1)
        case .topHalf: CGRect(x: 0, y: 0, width: 1, height: 0.5)
        case .bottomHalf: CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
        case .topLeft: CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .topRight: CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .bottomLeft: CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .bottomRight: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .center: CGRect(x: 0.2, y: 0.15, width: 0.6, height: 0.7)
        case .restore: CGRect(x: 0.14, y: 0.16, width: 0.5, height: 0.6)
        }
    }
}

extension PlacementFrame {
    /// Each slot's window within its screen, in unit coordinates (y down): from the engine's targets when it sent one
    /// per layout, otherwise from the layout itself.
    static func pictures(of hud: PlacementHUD) -> [CGRect] {
        let screen = hud.screen ?? hud.targets.reduce(CGRect.null) { $0.union($1) }
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        return hud.layouts.enumerated().map { index, layout in
            guard hud.targets.count == hud.layouts.count, !screen.isNull, screen.width > 0, screen.height > 0 else {
                return layout.unitRect
            }
            let target = hud.targets[index]
            let unit = CGRect(
                x: (target.minX - screen.minX) / screen.width, y: (screen.maxY - target.maxY) / screen.height,
                width: target.width / screen.width, height: target.height / screen.height
            ).intersection(whole)
            return unit.isNull || unit.isEmpty ? layout.unitRect : unit
        }
    }

    /// The screen's width over its height, within reason; 1.6 when unknown.
    static func aspect(of hud: PlacementHUD) -> CGFloat {
        guard let screen = hud.screen, screen.height > 0 else { return 1.6 }
        return min(max(screen.width / screen.height, 1.2), 2.4)
    }

    /// The island's width for this strip: its slots, or the longest name it can show, whichever is wider.
    static func width(of hud: PlacementHUD) -> CGFloat {
        let pitch = HUDMetrics.slotPitch
        let slots = CGFloat(hud.layouts.count) * pitch - (pitch - HUDMetrics.slot.width)
        let names = (hud.layouts.map(\.title) + [hud.failure].compactMap { $0 }).map { HUDType.label.width($0) }
        let label = (names.max() ?? 0) + 16
        return (max(slots, label) + HUDMetrics.stripPadding * 2).rounded(.up).clamped(to: HUDMetrics.stripMinWidth...640)
    }
}

// MARK: - Switcher

/// The switcher (apps, tabs, sound outputs) on the island: a tile per item, the highlight on the one under the finger,
/// its name below. More items than fit scroll so the highlight stays in view.
struct ScrubView: View {
    let frame: ScrubFrame
    let calm: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let still = calm || reduceMotion
        let count = frame.items.count
        let shown = min(count, HUDMetrics.tilesInView)
        let pitch = HUDMetrics.tilePitch
        let tile = HUDMetrics.tile
        let row = CGFloat(shown) * pitch - (pitch - tile.width)
        let first = min(max(frame.highlight - Double(shown - 1) / 2, 0), Double(count - shown))
        VStack(spacing: 0) {
            ZStack(alignment: .leading) {
                SlotHighlight(radius: 12)
                    .frame(width: tile.width, height: tile.height)
                    .offset(x: pitch * CGFloat(frame.highlight - first))
                HStack(spacing: pitch - tile.width) {
                    ForEach(Array(frame.items.enumerated()), id: \.offset) { index, item in
                        let near = 1 - min(abs(frame.highlight - Double(index)), 1)
                        Tile(item: item)
                            .frame(width: tile.width, height: tile.height)
                            .opacity(Ramp.mix(0.55, 1, near))
                            .scaleEffect(index == frame.selected && !still ? 1 + CGFloat(frame.pick) : 1)
                    }
                }
                .offset(x: -pitch * CGFloat(first))
            }
            .frame(width: row, height: tile.height, alignment: .leading)
            .mask {
                // Items scrolled past the ends fade out.
                LinearGradient(
                    stops: count > shown
                        ? [
                            .init(color: .clear, location: 0), .init(color: .black, location: 0.06),
                            .init(color: .black, location: 0.94), .init(color: .clear, location: 1),
                        ]
                        : [.init(color: .black, location: 0), .init(color: .black, location: 1)],
                    startPoint: .leading, endPoint: .trailing)
            }
            .padding(.top, HUDMetrics.slotCentre - tile.height / 2)
            StripLabel(text: frame.label, previous: nil, swap: 1, caution: false, still: still)
                .frame(width: frame.width - HUDMetrics.stripPadding * 2, height: 18)
                .padding(.top, HUDMetrics.labelCentre - 9 - (HUDMetrics.slotCentre + tile.height / 2))
            Spacer(minLength: 0)
        }
        .frame(width: frame.width, height: HUDMetrics.stripHeight)
        .foregroundStyle(.white)
    }
}

extension ScrubFrame {
    /// The island's width for these items: the tiles in view, or the longest name, whichever is wider.
    static func width(of items: [ScrubHUD.Item]) -> CGFloat {
        let pitch = HUDMetrics.tilePitch
        let tiles = CGFloat(min(items.count, HUDMetrics.tilesInView)) * pitch - (pitch - HUDMetrics.tile.width)
        let label = (items.prefix(24).map { HUDType.label.width($0.title) }.max() ?? 0) + 16
        return (max(tiles, label) + HUDMetrics.stripPadding * 2).rounded(.up).clamped(to: HUDMetrics.stripMinWidth...640)
    }
}

private struct Tile: View {
    let item: ScrubHUD.Item

    var body: some View {
        if item.isApp {
            HUDAppIcon(bundleID: item.id, points: HUDMetrics.tileIcon)
        } else if let symbol = item.symbol {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.white)
        } else {
            Text(item.title.prefix(1).uppercased())
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: HUDMetrics.tileIcon, height: HUDMetrics.tileIcon)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(0.14)))
        }
    }
}

// MARK: - Shared

/// The highlight under the slot or tile the finger is on: it glides between them.
private struct SlotHighlight: View {
    let radius: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(.white.opacity(0.14))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(.white.opacity(0.22), lineWidth: 0.6)
            }
    }
}

/// The name under the strip: the selected layout's (or item's), or why nothing can be placed. A new name crossfades
/// in place; it does not move.
private struct StripLabel: View {
    let text: String
    let previous: String?
    let swap: Double
    let caution: Bool
    let still: Bool

    var body: some View {
        ZStack {
            if let previous {
                Text(previous).hud(.label)
                    .opacity(1 - Ramp.between(swap, 0, 0.5))
                    .blur(radius: still ? 0 : 2 * swap)
            }
            Text(text).hud(.label)
                .opacity(previous == nil ? 1 : Ramp.between(swap, 0.25, 1))
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .foregroundStyle(caution ? HUDColor.caution : .white.opacity(0.92))
    }
}

extension Comparable {
    fileprivate func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
