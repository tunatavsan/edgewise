import Foundation

/// The finger's side of the brightness boost. The top of the normal range is a wall, crossed in two stages so a slide
/// can never run into the boost by accident:
/// - a slide that arrives at the top stops there; pushing on only stretches the wall a little, and it springs back;
/// - a slide that starts at the top (`armed`) pulls against an elastic limit; pulled far enough, the boost snaps in.
///
/// In the boost the finger moves without acceleration over a long travel, so reaching the peak takes a full stroke,
/// and a slow finger settles on the `detents` (0, the boost's bottom, included, so leaving it is a deliberate move
/// too). Moving down through the bottom drops the boost and hands the rest of the travel back to the normal range.
public struct BoostDrive: Sendable, Equatable {
    /// Pad heights an armed slide pulls past the top before the boost snaps in, at a deliberate speed (about 15 mm).
    public static let snapPull = 0.20
    /// How quickly the elastic stretch stiffens.
    public static let stiffness = 0.08
    /// Pad heights from the bottom of the boost to the panel's peak (about 46 mm).
    public static let travel = 0.60
    /// Where the snap lands: just inside the boost, so the panel visibly starts to brighten.
    public static let snapLanding = 0.08
    /// Up to this speed (pad heights per second, about 60 mm/s) travel counts in full; above it, less and less.
    public static let pullSpeed = 0.78
    public static let boostSpeed = 0.78
    /// The most a wall the slide only ran into stretches, of the full stretch.
    public static let unarmedStretch = 0.4
    /// Finger travel, in pad heights, the boost holds on a detent (about 4.5 mm).
    public static let hold = 0.06
    /// Boost distance ahead of a slow finger at which a detent pulls the boost onto it.
    public static let pullIn = 0.03
    /// Pad heights per second; a faster finger passes detents (about 80 mm/s).
    public static let captureSpeed = 1.04
    static let smoothing = 0.03

    /// The share of upward travel that counts at `speed`: 1 when deliberate, down to `floor` for a flick.
    public static func resistance(speed: Double, limit: Double, floor: Double) -> Double {
        speed <= limit ? 1 : max(floor, limit / speed)
    }

    /// The elastic stretch for `pull` pad heights against a limit that gives at `limitPull`, 0...1.
    public static func elastic(_ pull: Double, limitPull: Double = snapPull, stiffness: Double = stiffness) -> Double {
        guard pull > 0 else { return 0 }
        return min((1 - exp(-pull / stiffness)) / (1 - exp(-limitPull / stiffness)), 1)
    }

    public enum Outcome: Sendable, Equatable {
        /// Pulling against the limit; `crossedHalf` is true on the move that passes half the way to the snap.
        case stretching(crossedHalf: Bool)
        case snapped
        case boosting
        /// The boost settled on a detent on this move.
        case caught
        /// The boost is holding on a detent.
        case holding
        /// The boost reached the panel's peak on this move.
        case reachedPeak
        /// The pull let go or the boost dropped; `rest` is the downward travel left for the normal range (<= 0).
        case released(rest: Double, droppedBoost: Bool)
    }

    /// Pad heights pulled past the top so far, before a snap.
    public private(set) var pull = 0.0
    /// Position in the boost range, 0...1; nil while off.
    public private(set) var boost: Double?
    /// Set at the start of each slide: only a slide that began at the top, or in the boost, can snap.
    public var armed = false
    /// Boost positions a slow finger settles on.
    public var detents: [Double] = []
    /// The detent the boost is holding on, if any.
    public private(set) var held: Double?
    private var escape = 0.0
    /// Smoothed finger speed in pad heights per second.
    public private(set) var speed = 0.0

    public init(boost: Double? = nil, armed: Bool = false) {
        self.boost = boost.map { min(max($0, 0), 1) }
        self.armed = armed
    }

    /// The elastic stretch the HUD shows, 0...1: quick at first, stiffening towards the snap. A wall the slide only
    /// ran into stretches a little and never reaches the snap.
    public var stretch: Double {
        guard boost == nil else { return 0 }
        return Self.elastic(pull) * (armed ? 1 : Self.unarmedStretch)
    }

    /// True when this move belongs to the boost rather than the normal range.
    public func claims(up: Double, levelAtTop: Bool) -> Bool {
        boost != nil || pull > 0 || (levelAtTop && up > 0)
    }

    /// Applies upward travel `up` (pad heights; negative is down) made over `dt` seconds. Upward travel is resisted
    /// by speed; travel back down is not.
    public mutating func push(_ up: Double, dt: Double = 1.0 / 125) -> Outcome {
        let dt = min(max(dt, 0.002), 0.05)
        speed += (1 - exp(-dt / Self.smoothing)) * (abs(up) / dt - speed)

        if let current = boost {
            guard let point = held else { return move(from: current, by: up) }
            escape += up
            guard abs(escape) > Self.hold else { return .holding }
            let past = escape - (escape > 0 ? Self.hold : -Self.hold)
            held = nil
            escape = 0
            return move(from: point, by: past)
        }

        let before = stretch
        let counted = up > 0 ? up * Self.resistance(speed: speed, limit: Self.pullSpeed, floor: 0.25) : up
        let next = pull + counted
        if next <= 0 {
            pull = 0
            return .released(rest: next, droppedBoost: false)
        }
        guard armed else {
            pull = min(next, Self.snapPull * 0.95)
            return .stretching(crossedHalf: false)
        }
        if next >= Self.snapPull - 1e-9 {
            pull = 0
            // Travel past the snap point carries on into the boost, so a quick push is not cut short.
            boost = min(Self.snapLanding + max(next - Self.snapPull, 0) / Self.travel, 1)
            return .snapped
        }
        pull = next
        return .stretching(crossedHalf: before < 0.5 && stretch >= 0.5)
    }

    private mutating func move(from current: Double, by up: Double) -> Outcome {
        let counted = up > 0 ? up * Self.resistance(speed: speed, limit: Self.boostSpeed, floor: 0.4) : up
        let next = current + counted / Self.travel
        if speed < Self.captureSpeed, counted != 0, let point = detent(from: current, to: next) {
            boost = point
            held = point
            escape = (next - point) * Self.travel
            return .caught
        }
        if next < 0 {
            boost = nil
            return .released(rest: next * Self.travel, droppedBoost: true)
        }
        if current >= 1, next >= 1 { return .holding }
        boost = min(next, 1)
        if next < 1 - Self.peakRearm { peakArmed = true }
        guard next >= 1, peakArmed else { return .boosting }
        peakArmed = false
        return .reachedPeak
    }

    /// The peak's tick comes again only after the boost has come this far down from it.
    static let peakRearm = 0.02
    private var peakArmed = true

    /// The first detent a move reaches or comes within `pullIn` of. The bottom (0) catches only on the way down.
    private func detent(from: Double, to: Double) -> Double? {
        let magnet = Magnet(points: detents, pullIn: Self.pullIn)
        return magnet.point(from: from, to: to, inside: -1...1)
    }

    /// The finger lifted: an unfinished pull springs back; a boost stays where it is.
    public mutating func relax() {
        pull = 0
        held = nil
        escape = 0
        speed = 0
    }

    public mutating func drop() {
        relax()
        peakArmed = true
        boost = nil
    }

    public mutating func set(boost value: Double) {
        relax()
        boost = min(max(value, 0), 1)
    }
}
