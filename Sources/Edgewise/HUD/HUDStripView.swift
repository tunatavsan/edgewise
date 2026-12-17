import AppKit
import EdgewiseCore
import SwiftUI

// MARK: - Window placement

/// Window placement on the island: a little screen, nearly square, with the window's place in it lit; the finger
/// picks a place by direction (the sides are halves, the corners quarters, the middle fills or centres), and the lit
/// window glides straight there, while a small light in the middle follows the finger. The layout's name (or why
/// nothing can be placed, in amber) is below.
struct PlacementView: View {
    let frame: PlacementFrame
    let calm: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let still = calm || reduceMotion
        let screen = PlacementFrame.screenSize(aspect: frame.aspect)
        VStack(spacing: 0) {
            PadScreen(frame: frame)
                .frame(width: screen.width, height: screen.height)
                .padding(.top, HUDMetrics.padInset)
            StripLabel(
                text: frame.label, previous: frame.previousLabel, swap: frame.labelSwap, caution: frame.failed,
                still: still
            )
            .frame(width: frame.size.width - HUDMetrics.padInset * 2, height: 18)
            .padding(.top, HUDMetrics.padLabelGap)
            Spacer(minLength: 0)
        }
        .frame(width: frame.size.width, height: frame.size.height)
        .foregroundStyle(.white)
    }
}

/// The little screen: its edge, faint lines halving it each way (where the halves and quarters meet), the chosen
/// window lit and glowing, and the finger's light.
private struct PadScreen: View {
    let frame: PlacementFrame

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let inner = CGRect(origin: .zero, size: size).insetBy(dx: HUDMetrics.padGap, dy: HUDMetrics.padGap)
            let screenShape = RoundedRectangle(cornerRadius: HUDMetrics.padScreenRadius, style: .continuous)
            ZStack(alignment: .topLeading) {
                screenShape.fill(.white.opacity(0.05))
                screenShape.strokeBorder(.white.opacity(frame.failed ? 0.18 : 0.3), lineWidth: 1)
                // Where the halves and quarters meet.
                Path { path in
                    path.move(to: CGPoint(x: size.width / 2, y: inner.minY + 4))
                    path.addLine(to: CGPoint(x: size.width / 2, y: inner.maxY - 4))
                    path.move(to: CGPoint(x: inner.minX + 4, y: size.height / 2))
                    path.addLine(to: CGPoint(x: inner.maxX - 4, y: size.height / 2))
                }
                .stroke(.white.opacity(0.1), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                if let window = frame.window {
                    let rect = CGRect(
                        x: inner.minX + window.minX * inner.width, y: inner.minY + window.minY * inner.height,
                        width: max(window.width * inner.width, 6), height: max(window.height * inner.height, 6)
                    ).insetBy(dx: 1.5, dy: 1.5)
                    let shape = RoundedRectangle(cornerRadius: HUDMetrics.padWindowRadius, style: .continuous)
                    let lit = LinearGradient(
                        colors: [.white.opacity(0.95), HUDColor.soundTip.opacity(0.78)], startPoint: .top,
                        endPoint: .bottom)
                    // The glow, then the window, then its title bar's line.
                    shape.fill(HUDColor.soundGlow.opacity(0.55))
                        .frame(width: rect.width, height: rect.height)
                        .blur(radius: 10)
                        .offset(x: rect.minX, y: rect.minY)
                    shape.fill(lit)
                        .frame(width: rect.width, height: rect.height)
                        .opacity(frame.restore ? 0.55 : 0.9)
                        .offset(x: rect.minX, y: rect.minY)
                    Capsule()
                        .fill(.black.opacity(0.16))
                        .frame(width: max(rect.width - 10, 2), height: 2)
                        .offset(x: rect.minX + 5, y: rect.minY + 5)
                    if frame.restore {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.black.opacity(0.55))
                            .frame(width: rect.width, height: rect.height)
                            .offset(x: rect.minX, y: rect.minY)
                    }
                }
                // The finger's light, from the middle the way it leans.
                let reach = CGSize(width: inner.width * 0.16, height: inner.height * 0.16)
                let dot = CGPoint(
                    x: min(max(size.width / 2 + frame.pointer.dx * reach.width, inner.minX + 6), inner.maxX - 6),
                    y: min(max(size.height / 2 - frame.pointer.dy * reach.height, inner.minY + 6), inner.maxY - 6))
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [.white, HUDColor.soundDeep.opacity(0.85), HUDColor.soundDeep.opacity(0)],
                            center: .center, startRadius: 0, endRadius: HUDMetrics.padDot / 2)
                    )
                    .frame(width: HUDMetrics.padDot, height: HUDMetrics.padDot)
                    .shadow(color: .black.opacity(0.35), radius: 2)
                    .offset(x: dot.x - HUDMetrics.padDot / 2, y: dot.y - HUDMetrics.padDot / 2)
                    .opacity(frame.failed ? 0 : 1)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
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
    /// The screen's width over its height, within reason; 1.6 when unknown.
    static func aspect(of hud: PlacementHUD) -> CGFloat {
        guard let screen = hud.screen, screen.height > 0 else { return 1.6 }
        return min(max(screen.width / screen.height, 1.2), 2.4)
    }

    /// The little screen's size for a screen of `aspect`: a fixed width, its height from the aspect within reason.
    static func screenSize(aspect: CGFloat) -> CGSize {
        let width = HUDMetrics.padScreenWidth
        return CGSize(width: width, height: min(max((width / aspect).rounded(), 100), 150))
    }

    /// The island's size around the little screen and the name under it.
    static func size(aspect: CGFloat) -> CGSize {
        let screen = screenSize(aspect: aspect)
        return CGSize(
            width: screen.width + HUDMetrics.padInset * 2,
            height: HUDMetrics.padInset + screen.height + HUDMetrics.padLabelGap + 18 + HUDMetrics.padBottom)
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
