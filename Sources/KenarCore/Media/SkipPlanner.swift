import Foundation

/// A seek that was sent and has not yet shown in the player's own report.
public struct PendingSeek: Sendable, Equatable {
    public var target: Double
    public var issuedAt: Date
    public var bundleID: String?
    public var title: String

    public init(target: Double, issuedAt: Date, bundleID: String?, title: String) {
        self.target = target
        self.issuedAt = issuedAt
        self.bundleID = bundleID
        self.title = title
    }

    /// How long a player gets to report a seek before it counts as ignored (a stale target must not drag later skips).
    public static let patienceSeconds = 3.0
    /// A report this close to the target means the player has arrived.
    public static let arrivedWithinSeconds = 1.5

    /// Whether skips should still build on `target`: the same item, recent, and the player not there yet.
    public func isOutstanding(nowPlaying: NowPlaying?, at date: Date) -> Bool {
        guard let nowPlaying, nowPlaying.bundleID == bundleID, nowPlaying.title == title else { return false }
        guard date.timeIntervalSince(issuedAt) < Self.patienceSeconds else { return false }
        guard let position = nowPlaying.position(at: date) else { return true }
        return abs(position - target) > Self.arrivedWithinSeconds
    }
}

public enum SkipPlan: Sendable, Equatable {
    /// Go to this position (seconds): the only skip that Chromium and Firefox accept.
    case seek(to: Double)
    /// Position or length unknown (a live stream): ask the player to skip by this many seconds, forward when positive.
    case skip(seconds: Double)
    /// Do nothing; the reason is short enough for the HUD.
    case refuse(String)
}

public enum SkipPlanner {
    /// Plans a skip of `seconds` (negative: back). `pending` is the last seek that was sent; while it is outstanding
    /// the next skip builds on its target, so quick taps add up before the player reports back.
    public static func plan(seconds: Double, nowPlaying: NowPlaying?, pending: PendingSeek?, at date: Date) -> SkipPlan {
        guard let nowPlaying else { return .refuse("Nothing is playing") }
        if nowPlaying.isAdvertisement { return .refuse("Can’t skip an ad") }
        guard let duration = nowPlaying.duration, duration > 0 else { return .skip(seconds: seconds) }

        let base: Double
        if let pending, pending.isOutstanding(nowPlaying: nowPlaying, at: date) {
            base = pending.target
        } else if let position = nowPlaying.position(at: date) {
            base = position
        } else {
            return .skip(seconds: seconds)
        }
        // One second before the end, so the seek does not end the item (and start the next one) by itself.
        return .seek(to: min(max(0, base + seconds), max(0, duration - 1)))
    }
}
