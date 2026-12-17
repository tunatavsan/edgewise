import CoreGraphics
import Foundation

/// The geometry of window placement, without any window or screen: where the three layouts land, which screen holds a
/// window, and how AppKit's coordinates (origin at the bottom left of the primary display, y up) turn into the
/// Accessibility API's (origin at the top left of the primary display, y down).
public enum PlacementGeometry {
    /// Left half, whole area, right half of `area` (a screen's visible frame), in that order. Both halves share the
    /// width exactly: an odd width gives the extra point to the right half, so nothing is left between them.
    public static func targets(in area: CGRect) -> [CGRect] {
        let leftWidth = (area.width / 2).rounded(.down)
        let left = CGRect(x: area.minX, y: area.minY, width: leftWidth, height: area.height)
        let right = CGRect(
            x: area.minX + leftWidth, y: area.minY, width: area.width - leftWidth, height: area.height)
        return [left, area, right]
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

    /// An AppKit rectangle as the Accessibility API wants it. `primary` is the primary display's frame in AppKit
    /// coordinates: the API measures from that display's top edge, whichever side of it other displays lie.
    public static func accessibilityRect(fromAppKit rect: CGRect, primary: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primary.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The inverse of `accessibilityRect(fromAppKit:primary:)`.
    public static func appKitRect(fromAccessibility rect: CGRect, primary: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primary.maxY - rect.maxY, width: rect.width, height: rect.height)
    }
}
