import Foundation

/// What the system says is playing, from whichever app plays it (Spotify, Music, a browser tab, a video player).
/// Times follow MediaRemote: `elapsed` was true at `timestamp` and runs on at `rate` from there.
public struct NowPlaying: Sendable, Equatable {
    /// The app that plays it; nil when the system did not say.
    public var bundleID: String?
    public var title: String
    public var artist: String
    public var album: String
    /// Seconds; nil for a live stream or when unknown.
    public var duration: Double?
    /// Seconds into the item at `timestamp`; nil when unknown.
    public var elapsed: Double?
    public var timestamp: Date?
    /// Playback rate: 1 while playing, 0 while paused.
    public var rate: Double
    /// Encoded image (JPEG or PNG) of the cover or the video thumbnail; nil when there is none.
    public var artwork: Data?
    /// Changes whenever the artwork does, so a view can tell a new picture without comparing the bytes.
    public var artworkID: String?
    /// An ad is playing; skipping is not allowed then.
    public var isAdvertisement: Bool

    public init(
        bundleID: String? = nil, title: String = "", artist: String = "", album: String = "", duration: Double? = nil,
        elapsed: Double? = nil, timestamp: Date? = nil, rate: Double = 0, artwork: Data? = nil,
        artworkID: String? = nil, isAdvertisement: Bool = false
    ) {
        self.bundleID = bundleID
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.elapsed = elapsed
        self.timestamp = timestamp
        self.rate = rate
        self.artwork = artwork
        self.artworkID = artworkID
        self.isAdvertisement = isAdvertisement
    }

    public var isPlaying: Bool { rate > 0 }

    /// Seconds into the item at `date`, running on from the last report while playing; nil when unknown. Never past
    /// the duration and never below 0.
    public func position(at date: Date) -> Double? {
        guard let elapsed else { return nil }
        var position = elapsed
        if rate > 0, let timestamp { position += rate * max(0, date.timeIntervalSince(timestamp)) }
        if let duration, duration > 0 { position = min(position, duration) }
        return max(0, position)
    }

    /// Same item as `other` (a new title, artist or app is a new item; a seek or pause is not).
    public func isSameItem(as other: NowPlaying) -> Bool {
        bundleID == other.bundleID && title == other.title && artist == other.artist && album == other.album
    }
}

/// A command for the app that is playing.
public enum MediaCommand: Sendable, Equatable {
    case togglePlayPause, play, pause, next, previous
    /// Move by this many seconds, forward when positive.
    case skip(seconds: Double)
    /// Go to this position, seconds from the start.
    case seek(to: Double)
}
