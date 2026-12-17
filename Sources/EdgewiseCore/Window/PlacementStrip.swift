import CoreGraphics
import Foundation

/// The window placement strip that the top edge offered before it was chosen by direction (`PlacementPad`): which
/// layouts it offers, left to right, where each puts the window in front, and which slot puts a window Edgewise placed
/// back where it was. The engine no longer uses the strip; `Slot`, `remembering`, `PlacedWindow` and
/// `PlacementMemory` serve the directional choice too.
public enum PlacementStrip {
    /// The strip, read left to right as the finger moves. It begins on fill, in the middle. Moving left gives narrower
    /// windows held to the left edge (two thirds, half, third); moving right, narrower ones held to the right edge.
    /// Center sits next to fill: both are centred on the screen, and macOS's own Window menu lists them in this order
    /// ("Fill", "Center"). Quarters and top and bottom halves are known to the geometry but not offered here.
    public static let standard: [WindowLayout] = [
        .leftThird, .leftHalf, .leftTwoThirds, .fill, .center, .rightTwoThirds, .rightHalf, .rightThird,
    ]

    /// The slot the finger begins on: fill, or the middle of a list without it.
    public static func start(of layouts: [WindowLayout]) -> Int {
        layouts.firstIndex(of: .fill) ?? layouts.count / 2
    }

    /// One place along the strip.
    public struct Slot: Sendable, Equatable {
        public var layout: WindowLayout
        /// The window still sits where Edgewise put it with `layout`: this slot puts it back, and `target` is the
        /// frame it had before.
        public var restores: Bool
        /// Where the window goes, AppKit coordinates.
        public var target: CGRect

        public init(layout: WindowLayout, restores: Bool, target: CGRect) {
            self.layout = layout
            self.restores = restores
            self.target = target
        }
    }

    public struct Plan: Sendable, Equatable {
        public var slots: [Slot]
        /// The slot the finger begins on.
        public var start: Int
        /// What was remembered for this window no longer holds (it was moved or resized by hand, or the frame it had
        /// is on another screen now): forget it.
        public var forget: Bool
    }

    /// The strip for a window at `window` (AppKit coordinates) on the screen `screens[screen]`, whose visible frame is
    /// `area`. `memory` is what Edgewise remembers of this window's last placement. When the window still sits where
    /// that placement put it, the slot of the layout it used becomes the restore slot, in the same place along the
    /// strip, so doing the same layout again undoes it.
    public static func plan(
        layouts: [WindowLayout] = standard, area: CGRect, gap: CGFloat, window: CGRect, memory: PlacedWindow?,
        screens: [CGRect], screen: Int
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
        let slots = layouts.map { layout in
            if let restorable, restorable.layout == layout {
                return Slot(layout: layout, restores: true, target: restorable.original)
            }
            return Slot(
                layout: layout, restores: false,
                target: PlacementGeometry.target(for: layout, in: area, gap: gap, window: window.size))
        }
        return Plan(slots: slots, start: start(of: layouts), forget: forget)
    }

    /// What to remember after placing a window with `layout`. `kept` is what was remembered while the window still sat
    /// where Edgewise had put it (its frame from before then is kept, so a second layout still goes back to the very
    /// first frame), `before` the window's frame just before this placement, `requested` the target and `result` the
    /// frame it took. nil when the window ended where it began: there is nothing to put back.
    public static func remembering(
        _ layout: WindowLayout, kept: PlacedWindow?, before: CGRect, requested: CGRect, result: CGRect
    ) -> PlacedWindow? {
        let original = kept?.original ?? before
        if PlacementGeometry.matches(result, original, tolerance: PlacedWindow.tolerance) { return nil }
        return PlacedWindow(original: original, layout: layout, requested: requested, placed: result)
    }
}

/// One window Edgewise placed: where it was before and where it went. One level of history.
public struct PlacedWindow: Sendable, Equatable {
    /// A frame within this many points on every edge counts as the same frame: AppKit and the Accessibility API round
    /// differently, and some apps nudge a frame by a point.
    public static let tolerance: CGFloat = 2

    /// The frame before Edgewise placed it, AppKit coordinates.
    public var original: CGRect
    public var layout: WindowLayout
    /// The frame Edgewise asked for.
    public var requested: CGRect
    /// The frame the window took, read back after placing (an app may keep a minimum size or size increments).
    public var placed: CGRect

    public init(original: CGRect, layout: WindowLayout, requested: CGRect, placed: CGRect) {
        self.original = original
        self.layout = layout
        self.requested = requested
        self.placed = placed
    }

    /// Whether a window at `frame` still sits where Edgewise put it. Some apps settle a moment after the read-back, so
    /// the requested frame counts as well.
    public func holds(at frame: CGRect) -> Bool {
        PlacementGeometry.matches(frame, placed, tolerance: Self.tolerance)
            || PlacementGeometry.matches(frame, requested, tolerance: Self.tolerance)
    }
}

/// What Edgewise remembers of the windows it placed, one placement each, for the `capacity` most recently placed
/// windows. `Key` identifies a window: its window number, or its Accessibility element.
public struct PlacementMemory<Key: Equatable> {
    public let capacity: Int
    /// Most recently placed first.
    private var entries: [(key: Key, placed: PlacedWindow)] = []

    public init(capacity: Int = 32) {
        self.capacity = max(capacity, 1)
    }

    public var count: Int { entries.count }

    public func recall(_ key: Key) -> PlacedWindow? {
        entries.first { $0.key == key }?.placed
    }

    /// Remembers `placed` for `key`, replacing what was there, and drops the least recently placed window beyond
    /// `capacity`.
    public mutating func remember(_ placed: PlacedWindow, for key: Key) {
        entries.removeAll { $0.key == key }
        entries.insert((key, placed), at: 0)
        if entries.count > capacity { entries.removeLast(entries.count - capacity) }
    }

    public mutating func forget(_ key: Key) {
        entries.removeAll { $0.key == key }
    }
}

extension PlacementMemory: Sendable where Key: Sendable {}
