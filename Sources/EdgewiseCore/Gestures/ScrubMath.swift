import Foundation

/// The top-edge scrub's position: which item the finger is on, and how far it leads toward the next.
public enum ScrubMath {
    /// `count` is the number of items for a strip, nil for tabs (steps either way, no ends). `start` is the item the
    /// finger begins on (the middle layout of window placement, the current output); a strip clamps to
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

    /// Window placement lists three layouts (left half, fill, right half) and begins on the middle one.
    public static let placementStart = 1

    /// A tab scrub moves at most this many tabs.
    public static let maxTabSteps = 40
}
