import Foundation

/// The top-edge scrub's position: which item the finger is on, and how far it leads toward the next.
public enum ScrubMath {
    /// `count` is the number of items for a strip, nil for tabs (steps either way, no ends). `start` is the item the
    /// finger begins on (fill for window placement, the current output); a strip clamps to
    /// `0...count - 1` whatever the start.
    public static func position(
        millimetres: Double, step: Double, count: Int?, start: Int = 0
    ) -> (index: Int, lead: Double) {
        let raw = millimetres / max(step, 1)
        let offset = Int(raw.rounded())
        var index = start + offset
        if let count {
            index = min(max(index, 0), max(count - 1, 0))
        } else {
            index = min(max(index, -maxTabSteps), maxTabSteps)
        }
        return (index, min(max(raw - Double(index - start), -1), 1))
    }

    /// The window placement strip began on fill, in its middle. The engine now chooses placements by direction
    /// (`PlacementPad`); the strip's math stays for the HUD's previews of a strip.
    public static var placementStart: Int { PlacementStrip.start(of: PlacementStrip.standard) }

    /// The farthest window placement slot must be reached within this much sideways travel. The pad is about 125 mm
    /// wide and the finger rests near its middle, so about 60 mm lie on either side; 45 mm leaves room for a finger
    /// that rests 10 mm off the middle and for the travel that starts the scrub.
    public static let placementReachMillimetres = 45.0

    /// The step window placement uses: the setting, made shorter when it would put the farthest slot beyond
    /// `placementReachMillimetres` (a slot is chosen from half a step before it). The default 12 mm is left as it is:
    /// the slot four steps away is chosen at 42 mm.
    public static func placementStep(_ step: Double, count: Int, start: Int) -> Double {
        let farthest = max(start, count - 1 - start)
        guard farthest > 0 else { return step }
        return min(step, placementReachMillimetres / (Double(farthest) - 0.5))
    }

    /// The position along the window placement strip: `position` with `placementStep`.
    public static func placementPosition(
        millimetres: Double, step: Double, count: Int, start: Int
    ) -> (index: Int, lead: Double) {
        position(
            millimetres: millimetres, step: placementStep(step, count: count, start: start), count: count, start: start)
    }

    /// A tab scrub moves at most this many tabs.
    public static let maxTabSteps = 40
}
