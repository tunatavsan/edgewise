import Foundation

/// The last brightness flick: its stop in nits, which way, and when it lifted (frame time, ms). A flick the same way
/// soon after goes on from that stop, even while the light is still gliding there.
public struct FlickMemory: Sendable, Equatable {
    public var from: Double
    public var stop: Double
    public var direction: Double
    public var time: Double

    public init(from: Double, stop: Double, direction: Double, time: Double) {
        self.from = from
        self.stop = stop
        self.direction = direction
        self.time = time
    }
}

/// What a brightness stroke looked like when the finger lifted. Times are frame-clock milliseconds, lengths pad heights.
public struct FlickStroke: Sendable, Equatable {
    /// Net travel since the first move, up positive.
    public var travel: Double
    public var firstMove: Double?
    public var lastMove: Double?
    /// Smoothed finger speed at the lift, pad heights per second.
    public var fingerSpeed: Double
    /// The lift's frame time.
    public var liftTime: Double
    /// The panel's white in nits where the stroke began (the boost's position counts).
    public var startNits: Double

    public init(
        travel: Double, firstMove: Double?, lastMove: Double?, fingerSpeed: Double, liftTime: Double, startNits: Double
    ) {
        self.travel = travel
        self.firstMove = firstMove
        self.lastMove = lastMove
        self.fingerSpeed = fingerSpeed
        self.liftTime = liftTime
        self.startNits = startNits
    }
}

/// Decides, as a brightness stroke lifts, whether it was a flick and where it goes. The thresholds are the author's
/// measured ones (see `FlickHold`); v1 kept this inside the engine.
public enum FlickJudge {
    /// The finger must still have been moving this recently before the lift (ms): one that stopped is a slide.
    public static let maximumGapMilliseconds = 30.0
    /// A flick the same way within this long of the last continues from its stop (ms).
    public static let memoryMilliseconds = 1500.0

    public enum Rejection: Sendable, Equatable {
        case slow, long, stoppedBeforeLifting
    }

    public enum Verdict: Sendable, Equatable {
        /// A flick to `stop` nits; `start` is where it counted from after following the last flick.
        case stop(Double, memory: FlickMemory)
        /// A stroke that is not a flick. `nearMiss` is true when it was close enough to be worth a log line.
        case rejected(Rejection, nearMiss: Bool)
        /// A flick with no stop that way.
        case noStopThatWay
    }

    public static func judge(
        _ stroke: FlickStroke, previous: FlickMemory?, floor: Double, top: Double, peak: Double?
    ) -> Verdict? {
        guard let first = stroke.firstMove, stroke.travel != 0 else { return nil }
        let milliseconds = stroke.liftTime - first
        let gap = stroke.lastMove.map { stroke.liftTime - $0 } ?? .infinity
        let short = abs(stroke.travel) <= FlickHold.limit(at: milliseconds)
        guard milliseconds <= FlickHold.milliseconds, short, gap <= maximumGapMilliseconds,
            stroke.fingerSpeed >= BoostDrive.captureSpeed
        else {
            let near = milliseconds <= 400 && abs(stroke.travel) <= FlickHold.quickTravel * 1.3
            let reason: Rejection =
                milliseconds > FlickHold.milliseconds ? .slow : !short ? .long : .stoppedBeforeLifting
            return .rejected(reason, nearMiss: near)
        }
        let direction: Double = stroke.travel > 0 ? 1 : -1
        var start = stroke.startNits
        if let previous, previous.direction == direction, stroke.liftTime - previous.time <= memoryMilliseconds {
            let tolerance = max(4, start * 0.02)
            let low = min(previous.from, previous.stop) - tolerance
            let high = max(previous.from, previous.stop) + tolerance
            if (low...high).contains(start) { start = previous.stop }
        }
        guard let stop = BrightnessFlick.next(from: start, towards: direction, floor: floor, top: top, peak: peak)
        else { return .noStopThatWay }
        return .stop(stop, memory: FlickMemory(from: start, stop: stop, direction: direction, time: stroke.liftTime))
    }
}

extension FlickHold {
    /// A held stroke whose finger stopped sends no moves; once it is past a flick's time it can no longer be one.
    public static func isOverdue(holding: Bool, firstMove: Double?, time: Double) -> Bool {
        guard holding, let firstMove else { return false }
        return time - firstMove > milliseconds
    }
}
