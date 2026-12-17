import CoreGraphics
import Foundation

/// Window placement chosen like a joystick: the finger rests in the top strip until the ready tick, then the way it
/// moves from where it rested picks the layout. Within a small dead zone it is the middle (fill, or shrink to the
/// middle, proportions kept, when the window already fills the screen); otherwise one of eight directions by angle: halves along the axes, quarters
/// on the diagonals.
public enum PlacementPad {
    /// What the finger points at. The raw values are the order of `PlacementHUD.layouts`: the middle first, then the
    /// halves (left, right, top, bottom), then the quarters (top left, top right, bottom left, bottom right).
    public enum Choice: Int, Sendable, Equatable, CaseIterable {
        case middle, leftHalf, rightHalf, topHalf, bottomHalf, topLeft, topRight, bottomLeft, bottomRight

        /// The layout a direction gives; nil for the middle, whose layout depends on the window (`Middle`).
        public var layout: WindowLayout? {
            switch self {
            case .middle: nil
            case .leftHalf: .leftHalf
            case .rightHalf: .rightHalf
            case .topHalf: .topHalf
            case .bottomHalf: .bottomHalf
            case .topLeft: .topLeft
            case .topRight: .topRight
            case .bottomLeft: .bottomLeft
            case .bottomRight: .bottomRight
            }
        }

        /// The eight directions counter-clockwise from east, 45° apart.
        static let sectors: [Choice] = [
            .rightHalf, .topRight, .topHalf, .topLeft, .leftHalf, .bottomLeft, .bottomHalf, .bottomRight,
        ]
    }

    /// How the finger's travel becomes a choice. Millimetres on the pad; upward travel is multiplied by `upwardGain`
    /// before anything else, so every threshold below is in those scaled millimetres.
    public struct Tuning: Sendable, Equatable {
        /// Leaving the middle takes this much travel. 4 mm is clearly more than a resting finger's jitter (the strip
        /// arms only after the finger stayed within 1 mm for its rest time) and well under a deliberate nudge.
        public var deadZoneMillimetres = 4.0
        /// Coming back to the middle takes being within this much: the ring between the two never flickers.
        public var returnMillimetres = 3.0
        /// Upward travel counts this many times over. The finger rests in the top strip (the top 0.18 of the height,
        /// 13.8 mm on a 14-inch MacBook Pro), so above it lies at most that much pad and typically half of it: the
        /// author's top-edge landings were 0-15 mm below the edge, a strip's middle is 6.9 mm. Twice over, the top
        /// half needs 2 mm up and the top quarters 1.4 mm up (with 2.8 mm sideways), which a finger 3 mm below the
        /// edge still has; below and sideways lie 60-75 mm.
        public var upwardGain = 2.0
        /// A direction is kept until the finger is this many degrees past the boundary into the next one.
        public var hysteresisDegrees = 8.0
        /// The pointer the HUD draws is clamped to this many dead-zone radii.
        public var pointerLimit = 2.5

        public init() {}
    }

    /// The travel the choice works with: upward travel multiplied by the gain. `x` right, `y` up, millimetres.
    public static func scaled(_ displacement: CGVector, tuning: Tuning = Tuning()) -> CGVector {
        CGVector(dx: displacement.dx, dy: displacement.dy > 0 ? displacement.dy * tuning.upwardGain : displacement.dy)
    }

    /// The choice for a finger `displacement` millimetres from where it rested (x right, y up), given the choice it
    /// had (`previous`), so the dead-zone ring and the sector boundaries have hysteresis.
    public static func choice(
        displacement: CGVector, previous: Choice = .middle, tuning: Tuning = Tuning()
    ) -> Choice {
        let v = scaled(displacement, tuning: tuning)
        let distance = hypot(v.dx, v.dy)
        guard distance.isFinite else { return previous }
        let radius = previous == .middle ? tuning.deadZoneMillimetres : tuning.returnMillimetres
        if distance < radius { return .middle }
        var degrees = atan2(v.dy, v.dx) * 180 / .pi
        if degrees < 0 { degrees += 360 }
        if let kept = Choice.sectors.firstIndex(of: previous) {
            if angularDistance(degrees, Double(kept) * 45) <= 22.5 + tuning.hysteresisDegrees { return previous }
        }
        let sector = Int((degrees / 45).rounded()) % 8
        return Choice.sectors[sector]
    }

    /// The finger's place for the HUD: the scaled travel as a share of the dead-zone radius (within the unit circle is
    /// the middle), x right and y up, at most `pointerLimit` long.
    public static func pointer(displacement: CGVector, tuning: Tuning = Tuning()) -> CGVector {
        let v = scaled(displacement, tuning: tuning)
        let radius = max(tuning.deadZoneMillimetres, 0.001)
        var x = v.dx / radius
        var y = v.dy / radius
        guard x.isFinite, y.isFinite else { return .zero }
        let length = hypot(x, y)
        if length > tuning.pointerLimit {
            x *= tuning.pointerLimit / length
            y *= tuning.pointerLimit / length
        }
        return CGVector(dx: x, dy: y)
    }

    private static func angularDistance(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(d, 360 - d)
    }

    // MARK: Reach

    /// How much pad lies around a resting finger, millimetres.
    public struct Reach: Sendable, Equatable {
        public var up: Double
        public var down: Double
        public var left: Double
        public var right: Double
    }

    /// The pad around a finger resting at `x`, `y` (0...1, y up) on `surface`.
    public static func reach(x: Double, y: Double, surface: Surface) -> Reach {
        Reach(
            up: (1 - y) * surface.heightMillimetres, down: y * surface.heightMillimetres,
            left: x * surface.widthMillimetres, right: (1 - x) * surface.widthMillimetres)
    }

    /// The real travel that picks a half straight up (the top half) and straight down, left or right, millimetres.
    public static func travelToLeave(upward: Bool, tuning: Tuning = Tuning()) -> Double {
        upward ? tuning.deadZoneMillimetres / tuning.upwardGain : tuning.deadZoneMillimetres
    }

    // MARK: The window's choices

    /// What the middle does for the window in front.
    public enum Middle: String, Sendable, Equatable {
        /// The window does not fill the screen: fill it.
        case fill
        /// It fills the screen: shrink it to the middle, keeping its proportions (`centred`).
        case center
    }

    /// A filled window with nothing remembered shrinks to this share of its size in each direction.
    public static let shrinkShare: CGFloat = 0.72

    /// Where the middle puts a window that fills `area`: centred, at the size it had before Edgewise placed it
    /// (`remembered`, the original frame's size, unless that filled the area too), else at `shrinkShare` of its
    /// current size, so each window keeps its own
    /// proportions instead of every window taking one shape. Scaled down evenly, if needed, to fit inside the area less
    /// `gap` on every side; whole points.
    public static func centred(window: CGSize, remembered: CGSize?, in area: CGRect, gap: CGFloat = 0) -> CGRect {
        let inner = PlacementGeometry.target(for: .fill, in: area, gap: gap)
        var size: CGSize
        // A remembered frame that itself filled the area (a window filled by hand, then centred) would not shrink
        // anything: the share is used then, so fill and center keep taking turns.
        if let remembered, remembered.width > 0, remembered.height > 0,
            remembered.width < inner.width - fillTolerance || remembered.height < inner.height - fillTolerance
        {
            size = remembered
        } else {
            size = CGSize(width: window.width * shrinkShare, height: window.height * shrinkShare)
        }
        if size.width <= 0 || size.height <= 0 || !size.width.isFinite || !size.height.isFinite {
            size = CGSize(width: inner.width * shrinkShare, height: inner.height * shrinkShare)
        }
        let fit = min(1, inner.width / size.width, inner.height / size.height)
        let width = min((size.width * fit).rounded(), inner.width)
        let height = min((size.height * fit).rounded(), inner.height)
        let x = (area.midX - width / 2).rounded(.down)
        let y = (area.midY - height / 2).rounded(.down)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// A frame within this many points of the visible frame (or of the fill target with margins) on every edge fills
    /// the screen. Wide enough for the system's own Fill with or without tiled-window margins and for apps that round
    /// a frame by a few points; a window an app keeps at size increments (a terminal) counts when Edgewise filled it.
    public static let fillTolerance: CGFloat = 4

    /// Whether a window at `window` fills `area` (a visible frame), with `gap` the tiled-window margin. `memory` is what
    /// Edgewise remembers of the window: one it filled that has not moved since fills, whatever size the app took.
    public static func fills(window: CGRect, area: CGRect, gap: CGFloat, memory: PlacedWindow?) -> Bool {
        if let memory, memory.layout == .fill, memory.holds(at: window) { return true }
        return PlacementGeometry.matches(
            window, PlacementGeometry.target(for: .fill, in: area, gap: gap), tolerance: fillTolerance)
            || PlacementGeometry.matches(window, area, tolerance: fillTolerance)
    }

    public struct Plan: Sendable, Equatable {
        /// One slot per choice, in `Choice` order (index = `Choice.rawValue`).
        public var slots: [PlacementStrip.Slot]
        public var middle: Middle
        /// What was remembered for this window no longer holds (it was moved or resized by hand, or the frame it had
        /// is on another screen now): forget it.
        public var forget: Bool
    }

    /// The choices for a window at `window` (AppKit coordinates) on the screen `screens[screen]`, whose visible frame
    /// is `area`. `memory` is what Edgewise remembers of this window's last placement.
    public static func plan(
        area: CGRect, gap: CGFloat, window: CGRect, memory: PlacedWindow?, screens: [CGRect], screen: Int
    ) -> Plan {
        var restorable: PlacedWindow?
        var forget = false
        if let memory {
            let sameScreen = screens.isEmpty
                || PlacementGeometry.screenIndex(holding: memory.original, in: screens) == screen
            if memory.holds(at: window) && sameScreen {
                restorable = memory
            } else {
                forget = true
            }
        }
        let middle: Middle = fills(window: window, area: area, gap: gap, memory: restorable) ? .center : .fill
        let slots = Choice.allCases.map { choice -> PlacementStrip.Slot in
            if let layout = choice.layout {
                return PlacementStrip.Slot(
                    layout: layout, restores: false, target: PlacementGeometry.target(for: layout, in: area, gap: gap))
            }
            switch middle {
            case .fill:
                return PlacementStrip.Slot(
                    layout: .fill, restores: false, target: PlacementGeometry.target(for: .fill, in: area, gap: gap))
            case .center:
                return PlacementStrip.Slot(
                    layout: .center, restores: false,
                    target: centred(
                        window: window.size, remembered: restorable?.original.size, in: area, gap: gap))
            }
        }
        return Plan(slots: slots, middle: middle, forget: forget)
    }
}
