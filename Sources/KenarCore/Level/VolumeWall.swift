import Foundation

/// The elastic wall at the top of the volume range, and at the headphone limit below it. Pushing on stretches the wall
/// and it springs back; the level never goes further. The limit gives a little (like the unarmed brightness wall), the
/// top of the range gives fully.
public struct VolumeWall: Sendable, Equatable {
    /// Pad heights pushed past the wall, 0 when not pulling.
    public private(set) var pull = 0.0

    public init() {}

    public enum Step: Sendable, Equatable {
        /// Still against the wall; `stretch` is 0...1 and `cap` is the headphone limit as a level, when it is the wall.
        case stretching(stretch: Double, cap: Double?)
        /// The finger came back past the wall; `rest` (<= 0) is the downward travel left for the level.
        case released(rest: Double)
    }

    /// Whether this move belongs to the wall: already pulling, or the level sits at `ceiling` and the finger goes up.
    public func claims(up: Double, level: Double, ceiling: Double) -> Bool {
        pull > 0 || (level >= ceiling - 0.001 && up > 0)
    }

    /// Applies `up` pad heights (negative is down) made over `seconds`. Upward travel is resisted by speed.
    public mutating func push(up: Double, seconds: Double, ceiling: Double) -> Step {
        let speed = abs(up) / seconds
        let counted = up > 0 ? up * BoostDrive.resistance(speed: speed, limit: BoostDrive.pullSpeed, floor: 0.15) : up
        let next = pull + counted
        pull = max(next, 0)
        guard next >= 0 else { return .released(rest: next) }
        let isLimit = ceiling < 1
        let scale = isLimit ? BoostDrive.unarmedStretch : 1
        return .stretching(stretch: BoostDrive.elastic(pull) * scale, cap: isLimit ? ceiling : nil)
    }
}
