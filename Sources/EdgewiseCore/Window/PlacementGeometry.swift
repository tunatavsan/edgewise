import CoreGraphics
import Foundation

/// Where a layout puts a window. The names match the HUD's `PlacementHUD.Layout`, which adds `restore`.
public enum WindowLayout: String, Sendable, Equatable, CaseIterable {
    case leftHalf, fill, rightHalf
    case leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds
    case topHalf, bottomHalf, topLeft, topRight, bottomLeft, bottomRight
    /// A smaller window in the middle of the area.
    case center
}

/// The geometry of window placement, without any window or screen: where each layout lands, where a window the app
/// would not resize goes, which screen holds a window, and how AppKit's coordinates (origin at the bottom left of the
/// primary display, y up) turn into the Accessibility API's (origin at the top left of the primary display, y down).
public enum PlacementGeometry {
    /// A `center` window is at most this share of the area's width and height (and never larger than the window was).
    public static let centerWidthShare: CGFloat = 0.6
    public static let centerHeightShare: CGFloat = 0.75

    /// Where `layout` puts a window in `area` (a screen's visible frame, AppKit coordinates).
    ///
    /// `gap` is the system's tiled-window margin. It is kept from the area's edges and between neighbouring tiles, so a
    /// left half and a right half leave exactly `gap` between them and a left two thirds meets a right third the same
    /// way, as macOS's own tiling does. Widths and heights are whole points; the right column and the top row take the
    /// leftover point, so neighbours always meet exactly. `window` is the window's current size, which `center` keeps
    /// in each direction where it is the smaller.
    public static func target(
        for layout: WindowLayout, in area: CGRect, gap: CGFloat = 0, window: CGSize? = nil
    ) -> CGRect {
        let gap = usableGap(gap, in: area)
        let inner = area.insetBy(dx: gap, dy: gap)
        if layout == .center { return centered(in: area, inner: inner, window: window) }
        let columns = horizontal(layout, start: inner.minX, length: inner.width, gap: gap)
        let rows = vertical(layout, start: inner.minY, length: inner.height, gap: gap)
        return CGRect(x: columns.start, y: rows.start, width: columns.end - columns.start, height: rows.end - rows.start)
    }

    /// Left half, whole area, right half of `area`, without margins: the three the strip offered first.
    public static func targets(in area: CGRect) -> [CGRect] {
        [target(for: .leftHalf, in: area), target(for: .fill, in: area), target(for: .rightHalf, in: area)]
    }

    /// Where a window of `size` goes when the app would not take the target's size (a minimum or maximum size, size
    /// increments as Terminal has, or no resizing at all): centred on `target`, so a smaller window stays inside it. A
    /// window larger than the target is kept inside `area` (the visible frame) so it never hangs off the screen; one
    /// larger than the area itself keeps its left edge and its title bar (top edge) on screen.
    public static func fitted(_ size: CGSize, to target: CGRect, in area: CGRect) -> CGRect {
        var x = (target.midX - size.width / 2).rounded()
        var y = (target.midY - size.height / 2).rounded()
        if size.width >= area.width {
            x = area.minX
        } else {
            x = min(max(x, area.minX), area.maxX - size.width)
        }
        if size.height >= area.height {
            y = area.maxY - size.height
        } else {
            y = min(max(y, area.minY), area.maxY - size.height)
        }
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// Whether two frames are the same within `tolerance` points on every edge.
    public static func matches(_ a: CGRect, _ b: CGRect, tolerance: CGFloat) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance && abs(a.maxX - b.maxX) <= tolerance
            && abs(a.maxY - b.maxY) <= tolerance
    }

    /// The index of the screen that holds `window`: the one it overlaps most, or, for a window on none of them, the one
    /// whose centre is nearest. nil when there are no screens.
    public static func screenIndex(holding window: CGRect, in screens: [CGRect]) -> Int? {
        guard !screens.isEmpty else { return nil }
        var best: (index: Int, area: CGFloat)?
        for (index, frame) in screens.enumerated() {
            let overlap = frame.intersection(window)
            let area = overlap.isNull ? 0 : overlap.width * overlap.height
            if area > (best?.area ?? 0) { best = (index, area) }
        }
        if let best { return best.index }
        let centre = CGPoint(x: window.midX, y: window.midY)
        func distance(_ frame: CGRect) -> CGFloat {
            let dx = frame.midX - centre.x
            let dy = frame.midY - centre.y
            return dx * dx + dy * dy
        }
        return screens.indices.min { distance(screens[$0]) < distance(screens[$1]) }
    }

    /// The screen after `index` in reading order: left to right, and top to bottom where two share a left edge; after
    /// the last comes the first again. nil with fewer than two screens.
    public static func nextScreenIndex(after index: Int, in screens: [CGRect]) -> Int? {
        guard screens.count > 1, screens.indices.contains(index) else { return nil }
        let order = screens.indices.sorted { a, b in
            screens[a].minX != screens[b].minX ? screens[a].minX < screens[b].minX : screens[a].maxY > screens[b].maxY
        }
        guard let position = order.firstIndex(of: index) else { return nil }
        return order[(position + 1) % order.count]
    }

    /// `frame` carried from the visible frame `source` to the visible frame `destination` with its place and size kept
    /// in proportion, so a window on the left half of one screen is on the left half of the other. Whole points, and
    /// inside `destination`: a window that hung off its old screen is pulled onto the new one, and one larger than the
    /// destination is cut to it.
    public static func relocated(_ frame: CGRect, from source: CGRect, to destination: CGRect) -> CGRect {
        guard source.width > 0, source.height > 0 else { return fitted(frame.size, to: destination, in: destination) }
        let scaleX = destination.width / source.width
        let scaleY = destination.height / source.height
        let width = min((frame.width * scaleX).rounded(), destination.width)
        let height = min((frame.height * scaleY).rounded(), destination.height)
        let x = (destination.minX + (frame.minX - source.minX) * scaleX).rounded()
        let y = (destination.minY + (frame.minY - source.minY) * scaleY).rounded()
        return CGRect(
            x: min(max(x, destination.minX), destination.maxX - width),
            y: min(max(y, destination.minY), destination.maxY - height), width: width, height: height)
    }

    /// An AppKit rectangle as the Accessibility API wants it. `primary` is the primary display's frame in AppKit
    /// coordinates: the API measures from that display's top edge, whichever side of it other displays lie.
    public static func accessibilityRect(fromAppKit rect: CGRect, primary: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primary.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The inverse of `accessibilityRect(fromAppKit:primary:)`.
    public static func appKitRect(fromAccessibility rect: CGRect, primary: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primary.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    // MARK: Pieces

    /// A margin that leaves the area usable: never negative, never more than an eighth of its shorter side.
    private static func usableGap(_ gap: CGFloat, in area: CGRect) -> CGFloat {
        guard gap.isFinite else { return 0 }
        return max(0, min(gap, min(area.width, area.height) / 8))
    }

    /// The columns: halves split what is left after one gap, thirds what is left after two. The cuts are whole points
    /// from the left, so the last column takes the leftover.
    private static func horizontal(
        _ layout: WindowLayout, start: CGFloat, length: CGFloat, gap: CGFloat
    ) -> (start: CGFloat, end: CGFloat) {
        let end = start + length
        let half = ((length - gap) / 2).rounded(.down)
        let third = ((length - 2 * gap) / 3).rounded(.down)
        let firstCut = start + third
        let secondCut = firstCut + gap + third
        switch layout {
        case .leftHalf, .topLeft, .bottomLeft: return (start, start + half)
        case .rightHalf, .topRight, .bottomRight: return (start + half + gap, end)
        case .leftThird: return (start, firstCut)
        case .centerThird: return (firstCut + gap, secondCut)
        case .rightThird: return (secondCut + gap, end)
        case .leftTwoThirds: return (start, secondCut)
        case .rightTwoThirds: return (firstCut + gap, end)
        case .fill, .topHalf, .bottomHalf, .center: return (start, end)
        }
    }

    /// The rows, in AppKit's y-up terms: the bottom half starts at the area's bottom edge, the top half takes the
    /// leftover point.
    private static func vertical(
        _ layout: WindowLayout, start: CGFloat, length: CGFloat, gap: CGFloat
    ) -> (start: CGFloat, end: CGFloat) {
        let half = ((length - gap) / 2).rounded(.down)
        switch layout {
        case .bottomHalf, .bottomLeft, .bottomRight: return (start, start + half)
        case .topHalf, .topLeft, .topRight: return (start + half + gap, start + length)
        default: return (start, start + length)
        }
    }

    private static func centered(in area: CGRect, inner: CGRect, window: CGSize?) -> CGRect {
        var width = min((area.width * centerWidthShare).rounded(.down), inner.width)
        var height = min((area.height * centerHeightShare).rounded(.down), inner.height)
        if let window, window.width > 0, window.height > 0 {
            width = min(width, window.width.rounded())
            height = min(height, window.height.rounded())
        }
        let x = (area.midX - width / 2).rounded(.down)
        let y = (area.midY - height / 2).rounded(.down)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
