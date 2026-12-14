import AppKit
import ImageIO
import KenarCore
import Synchronization
import os

private let musicLog = Logger(subsystem: "com.tavsan.kenar", category: "music")

/// What Spotify is playing, from the notification Spotify posts on every change: no permission, no polling. The
/// cover comes from Spotify's public oEmbed endpoint (300 px), fetched once per song and kept for the last 30.
@MainActor final class NowPlaying {
    static let shared = NowPlaying()

    /// Called with each card to show, and again with its cover once that has loaded.
    var onCard: ((TrackCard) -> Void)?
    private(set) var current: TrackCard?
    private var lastGesture: (command: TrackCommand, at: Date, side: Double?)?
    /// The card last put on screen; a cover arriving soon after is sent to it.
    private var shown: TrackCard?
    private var covers: [String: (image: Data, accent: TrackCard.Colour?)] = [:]
    private var coverOrder: [String] = []
    private var loading: Set<String> = []
    /// Covers by image address: the next song of the same album needs no second download.
    private var images: [URL: Data] = [:]
    private var imageOrder: [URL] = []
    /// The connections to Spotify's two hosts are opened ahead of a change of song, so the cover's two requests skip
    /// the handshakes (about 135 ms each, measured 2026-12-14).
    private var warmedAt = Date.distantPast
    private var warmTask: Task<Void, Never>?
    /// The last cover lookup and image: warming repeats them past the cache, so the very connections the next cover
    /// takes are open (a HEAD to the hosts left the next cover at 300-600 ms instead of about 180, 2026-12-14).
    private var lastLookup: URL?
    private var lastImage: URL?
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 4
        configuration.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: configuration)
    }()
    private var observer: (any NSObjectProtocol)?
    /// A seek Kenar sent, kept a moment to log where Spotify says the song went.
    private var sentSeek: (target: Double, at: Date)?

    /// The song and where it stands, for the engine's own thread: the top-edge seek starts from it.
    struct Snapshot: Sendable {
        var id: String
        var duration: Double
        var position: Double
        /// System uptime of `position`.
        var stamp: TimeInterval
        var playing: Bool

        func position(at uptime: TimeInterval) -> Double {
            min(max(position + (playing ? uptime - stamp : 0), 0), duration)
        }
    }
    nonisolated static let snapshot = Mutex<Snapshot?>(nil)

    private struct State: Sendable {
        var id: String
        var title: String
        var artist: String
        var album: String
        var player: String
        var duration: Double?
        var position: Double?
    }

    func start() {
        guard observer == nil else { return }
        restore()
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main
        ) { note in
            let info = note.userInfo ?? [:]
            let number = { (key: String) -> Double? in (info[key] as? NSNumber)?.doubleValue }
            let state = State(
                id: info["Track ID"] as? String ?? "", title: info["Name"] as? String ?? "",
                artist: info["Artist"] as? String ?? "", album: info["Album"] as? String ?? "",
                player: info["Player State"] as? String ?? "",
                duration: number("Duration").map { $0 / 1000 }, position: number("Playback Position"))
            MainActor.assumeIsolated { NowPlaying.shared.receive(state) }
        }
        musicLog.info("listening for Spotify")
    }

    /// Stops listening, so no cover is fetched while the song card is off.
    func stop() {
        guard let observer else { return }
        DistributedNotificationCenter.default().removeObserver(observer)
        self.observer = nil
        musicLog.info("stopped listening for Spotify")
    }

    /// A bottom-edge gesture sent `command`: the change Spotify reports next is the user's doing.
    /// `side` is the way the finger flicked (+1 right, -1 left), nil for a tap.
    func noteGesture(_ command: TrackCommand, side: Double? = nil) {
        lastGesture = (command, Date(), side)
        guard command != .playPause else { return }
        warm()
        // The card comes up at once on the song still playing; the next one slides into it when Spotify reports,
        // so the flick answers without waiting for Spotify.
        guard var card = current, onCard != nil else { return }
        card.position =
            Self.snapshot.withLock { $0 }?.position(at: ProcessInfo.processInfo.systemUptime) ?? card.position
        card.stamp = Date()
        card.reason = .changed
        card.side = nil
        shown = card
        onCard?(card)
    }

    /// Opens the connections to Spotify's hosts, at most every 10 seconds.
    private func warm() {
        guard Date().timeIntervalSince(warmedAt) > 10 else { return }
        warmedAt = Date()
        let fallback = ["https://open.spotify.com/oembed", "https://i.scdn.co/image/"].compactMap(URL.init(string:))
        // The lookup is a kilobyte, so it is asked again; the image only by its head, so nothing is downloaded.
        for (url, method) in [(lastLookup ?? fallback[0], "GET"), (lastImage ?? fallback[1], "HEAD")] {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
            request.httpMethod = method
            session.dataTask(with: request).resume()
        }
    }

    /// Warms the connections a few seconds before the song on show ends.
    private func scheduleWarm(_ state: State) {
        warmTask?.cancel()
        warmTask = nil
        guard state.player == "Playing", let duration = state.duration, let position = state.position else { return }
        let wait = duration - position - 5
        guard wait > 0 else { return warm() }
        warmTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.warm()
        }
    }

    /// Where the last report is kept, so a restart of Kenar (every install) still knows the song: Spotify reports
    /// only on a change, and until then the top-edge seek had nothing to start from (2026-12-14 18:22).
    private static let savedKey = "nowPlaying.last"

    private func save(_ state: State) {
        var saved: [String: Any] = [
            "id": state.id, "title": state.title, "artist": state.artist, "album": state.album, "player": state.player,
            "at": Date().timeIntervalSince1970,
        ]
        saved["duration"] = state.duration
        saved["position"] = state.position
        UserDefaults.standard.set(saved, forKey: Self.savedKey)
    }

    /// Takes the last report back when it is recent and Spotify has not been restarted since; a playing song is moved
    /// on by the time that passed. The next report from Spotify replaces it.
    private func restore() {
        guard current == nil, let saved = UserDefaults.standard.dictionary(forKey: Self.savedKey),
            let id = saved["id"] as? String, let at = saved["at"] as? Double,
            let duration = saved["duration"] as? Double, var position = saved["position"] as? Double,
            let spotify = NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").first,
            let launched = spotify.launchDate
        else { return }
        let age = Date().timeIntervalSince1970 - at
        let player = saved["player"] as? String ?? ""
        guard age >= 0, age < 15 * 60, launched.timeIntervalSince1970 < at, player != "Stopped" else { return }
        if player == "Playing" { position += age }
        guard position < duration else { return }
        let state = State(
            id: id, title: saved["title"] as? String ?? "", artist: saved["artist"] as? String ?? "",
            album: saved["album"] as? String ?? "", player: player, duration: duration, position: position)
        // Taken in like a first report: it shows no card, it only makes the song known.
        receive(state, saving: false)
        musicLog.info("song restored from \(Int(age), privacy: .public) s ago")
        loadCover(for: id)
    }

    private func receive(_ state: State, saving: Bool = true) {
        guard state.player != "Stopped", !state.id.isEmpty else {
            current = nil
            Self.snapshot.withLock { $0 = nil }
            UserDefaults.standard.removeObject(forKey: Self.savedKey)
            return
        }
        if saving { save(state) }
        let snapshot = state.duration.flatMap { duration in
            state.position.map { position in
                Snapshot(
                    id: state.id, duration: duration, position: position,
                    stamp: ProcessInfo.processInfo.systemUptime, playing: state.player == "Playing")
            }
        }
        Self.snapshot.withLock { $0 = snapshot }
        scheduleWarm(state)
        if let sent = sentSeek, Date().timeIntervalSince(sent.at) < 3 {
            sentSeek = nil
            let reported = state.position.map { String(format: "%.1f s", $0) } ?? "no position"
            musicLog.info(
                "seek: Spotify reports \(reported, privacy: .public), asked \(String(format: "%.1f s", sent.target), privacy: .public)")
        }
        let previous = current
        let recent = lastGesture.flatMap { Date().timeIntervalSince($0.at) < 2 ? $0 : nil }
        let gesture = recent?.command
        let playing = state.player == "Playing"
        // The first report after Kenar starts is no change of song: only a gesture of the user's makes it a card.
        let known = previous != nil
        let newSong = known && previous?.id != state.id
        let reason: TrackCard.Reason? =
            switch gesture {
            case .next: newSong || !known ? .next : nil
            // "Previous" a few seconds into a song starts it again: same song, back at the start.
            case .previous: newSong || !known || (state.position ?? .infinity) < 3 ? .previous : nil
            case .playPause: !known || previous?.playing != playing ? (playing ? .resumed : .paused) : nil
            case nil: newSong && playing ? .changed : nil
            }
        let cached = covers[state.id]
        let card = TrackCard(
            id: state.id, title: state.title, artist: state.artist, album: state.album, playing: playing,
            duration: state.duration, position: state.position, stamp: Date(), artwork: cached?.image,
            reason: reason ?? previous?.reason ?? .changed, accent: cached?.accent,
            side: reason == .next || reason == .previous ? recent?.side : nil)
        current = card
        // A seek, or a pause or resume made elsewhere, updates the state without a card.
        guard let reason else { return }
        lastGesture = nil
        shown = card
        musicLog.info(
            "song card: \(reason.rawValue, privacy: .public), cover \(cached == nil ? "loading" : "cached", privacy: .public)"
        )
        onCard?(card)
        if cached == nil { loadCover(for: card.id) }
    }

    /// The card of the song on show, standing at `position`: the top-edge seek's view while the finger moves.
    func card(at position: Double) -> TrackCard? {
        guard var card = current else { return nil }
        card.position = position
        card.stamp = Date()
        card.reason = .changed
        card.side = nil
        return card
    }

    /// Kenar asked Spotify to move to `target`: the song stands there from now on, until Spotify reports.
    func noteSeek(to target: Double) {
        sentSeek = (target, Date())
        if var card = current {
            card.position = target
            card.stamp = Date()
            current = card
        }
        Self.snapshot.withLock { snapshot in
            snapshot?.position = target
            snapshot?.stamp = ProcessInfo.processInfo.systemUptime
        }
    }

    private func loadCover(for id: String) {
        guard !loading.contains(id), let track = id.split(separator: ":").last, id.hasPrefix("spotify:track:"),
            var lookup = URLComponents(string: "https://open.spotify.com/oembed")
        else { return }
        lookup.queryItems = [URLQueryItem(name: "url", value: "https://open.spotify.com/track/\(track)")]
        guard let url = lookup.url else { return }
        loading.insert(id)
        let started = Date()
        lastLookup = url
        Task {
            defer { self.loading.remove(id) }
            guard let (meta, _) = try? await self.session.data(from: url),
                let json = try? JSONSerialization.jsonObject(with: meta) as? [String: Any],
                let thumbnail = (json["thumbnail_url"] as? String).flatMap(URL.init(string:))
            else {
                musicLog.info("no cover for this song")
                return
            }
            let looked = Date()
            self.lastImage = thumbnail
            let image: Data
            if let known = self.images[thumbnail] {
                image = known
            } else {
                guard let (fetched, _) = try? await self.session.data(from: thumbnail), NSImage(data: fetched) != nil
                else {
                    musicLog.info("no cover for this song")
                    return
                }
                image = fetched
                self.images[thumbnail] = fetched
                self.imageOrder.append(thumbnail)
                if self.imageOrder.count > 30 { self.images[self.imageOrder.removeFirst()] = nil }
            }
            musicLog.info(
                "cover in \(Int(Date().timeIntervalSince(started) * 1000), privacy: .public) ms (lookup \(Int(looked.timeIntervalSince(started) * 1000), privacy: .public) ms)"
            )
            self.keep(image, for: id)
        }
    }

    private func keep(_ image: Data, for id: String) {
        let accent = Self.accent(of: image)
        if covers[id] == nil {
            coverOrder.append(id)
            if coverOrder.count > 30 { covers[coverOrder.removeFirst()] = nil }
        }
        covers[id] = (image, accent)
        if var card = current, card.id == id {
            card.artwork = image
            card.accent = accent
            current = card
        }
        // The card on screen gets its cover if it is still up; one shown long ago is not brought back.
        guard var card = shown, card.id == id, Date().timeIntervalSince(card.stamp) < 6 else { return }
        card.artwork = image
        card.accent = accent
        card.playing = current?.id == id ? current?.playing ?? card.playing : card.playing
        shown = card
        onCard?(card)
    }

    /// The cover's colour, weighted to its vivid pixels so a dark cover with one bright patch glows in that patch's
    /// colour; a grey cover gives its grey.
    private static func accent(of data: Data) -> TrackCard.Colour? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
            let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        let side = 12
        guard
            let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let raw = context.data else { return nil }
        let bytes = raw.assumingMemoryBound(to: UInt8.self)
        var red = 0.0
        var green = 0.0
        var blue = 0.0
        var total = 0.0
        for pixel in 0..<(side * side) {
            let r = Double(bytes[pixel * 4]) / 255
            let g = Double(bytes[pixel * 4 + 1]) / 255
            let b = Double(bytes[pixel * 4 + 2]) / 255
            let top = max(r, g, b)
            let saturation = top > 0 ? (top - min(r, g, b)) / top : 0
            let weight = 0.02 + saturation * saturation * top
            red += r * weight
            green += g * weight
            blue += b * weight
            total += weight
        }
        return TrackCard.Colour(red: red / total, green: green / total, blue: blue / total)
    }
}
