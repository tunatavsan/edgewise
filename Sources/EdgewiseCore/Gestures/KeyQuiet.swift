import Foundation

extension GestureThresholds {
    /// The quiet after typing a touch needs when it lands at `x` (0...1 across the width): longer in the outermost
    /// strip, where typing palms brush the pad. One rule for every gesture that lands there.
    func keyQuiet(atX x: Double) -> Double {
        min(x, 1 - x) < edgeTypingBand ? max(keyQuietMilliseconds, edgeTypingMilliseconds) : keyQuietMilliseconds
    }
}

extension Frame {
    /// A key was pressed after a touch landed at `down`. The 1 ms slack keeps clock rounding from reading the quiet
    /// that was already there as a key press.
    func keyPressed(since down: Double) -> Bool { sinceKeyPress < time - down - 1 }
}
