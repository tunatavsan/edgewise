import Foundation
import EdgewiseCore

/// Reports what plays and sends commands to the player, through a helper: `/usr/bin/perl` loads
/// `libEdgewiseNowPlaying.dylib`, because since macOS 15.4 only Apple-signed processes may read the now-playing info.
/// Lines go both ways over a pipe (see Sources/EdgewiseNowPlaying).
final class MediaController: MediaControlling, @unchecked Sendable {
    /// The seconds a command waits for the helper's answer before it counts as lost.
    private static let answerTimeoutSeconds = 2.0
    private static let firstRestartDelaySeconds = 0.5
    private static let longestRestartDelaySeconds = 30.0
    /// A helper that lived this long was healthy: the next restart starts the backoff again from the first delay.
    private static let stableSeconds = 10.0

    // Everything below is touched only on `queue`.
    private let queue = DispatchQueue(label: "Edgewise media", qos: .userInitiated)
    private var onChange: (@MainActor @Sendable (NowPlaying?) -> Void)?
    private var current: NowPlaying?
    private var started = false
    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var healthy = false
    private var restartDelay = MediaController.firstRestartDelaySeconds
    private var launchedAt: Double?
    private var generation = 0
    private var nextCommandID = 1
    private var waiting: [Int: Waiting] = [:]
    private var pendingSeek: PendingSeek?
    private var artworkCache: (id: String, data: Data)?

    private struct Waiting {
        var completion: @MainActor @Sendable (MediaResult) -> Void
        /// Runs when the helper says no, or does not answer.
        var failed: @Sendable () -> Void
        var succeeded: MediaResult
    }

    /// The helper is running and has reported at least once.
    var isHealthy: Bool { queue.sync { healthy } }

    var nowPlaying: NowPlaying? { queue.sync { current } }

    /// The helper's process id, nil while it is not running (for the probe and for tests of the restart).
    var helperProcessID: Int32? { queue.sync { process?.processIdentifier } }

    // MARK: Lifecycle

    func start(onChange: @escaping @MainActor @Sendable (NowPlaying?) -> Void) {
        queue.async {
            self.onChange = onChange
            guard !self.started else { return }
            self.started = true
            self.launchHelper()
        }
    }

    func stop() {
        queue.sync {
            started = false
            generation += 1
            shutDownHelper()
            current = nil
            healthy = false
            failAllWaiting()
        }
    }

    /// Where the dylib is: in the app bundle, or next to the executable in a development build.
    static func dylibURL() -> URL? {
        let name = "libEdgewiseNowPlaying.dylib"
        var candidates = [Bundle.main.bundleURL.appendingPathComponent("Contents/Frameworks/\(name)")]
        if let executable = Bundle.main.executableURL {
            candidates.append(executable.deletingLastPathComponent().appendingPathComponent(name))
        }
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// perl's own DynaLoader loads the dylib and calls its entry point, which runs until stdin closes.
    private static let script = """
        use DynaLoader;
        my $library = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();
        my $entry = DynaLoader::dl_find_symbol($library, "edgewise_now_playing_run") or die "no entry point";
        DynaLoader::dl_install_xsub("main::run", $entry);
        run();
        """

    private func launchHelper() {
        guard started, let dylib = Self.dylibURL() else {
            scheduleRestart()
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-e", Self.script, dylib.path]
        // Nothing from the app's environment: PERL5OPT and PERL5LIB would make perl load other code before ours.
        process.environment = ["PATH": "/usr/bin:/bin"]
        let stdin = Pipe()
        let stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        generation += 1
        let mine = generation
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                // End of file: the helper is gone. Closing here, on the handler's own thread, frees the descriptor
                // (one leaked per restart otherwise) without racing a read in flight.
                handle.readabilityHandler = nil
                try? handle.close()
                return
            }
            guard let self else { return }
            self.queue.async { if self.generation == mine { self.receive(data) } }
        }
        process.terminationHandler = { [weak self] _ in
            guard let self else { return }
            self.queue.async { if self.generation == mine { self.helperExited() } }
        }
        do {
            try process.run()
        } catch {
            stdout.fileHandleForReading.readabilityHandler = nil
            for handle in [stdout.fileHandleForReading, stdout.fileHandleForWriting, stdin.fileHandleForReading,
                stdin.fileHandleForWriting]
            {
                try? handle.close()
            }
            scheduleRestart()
            return
        }
        // A write to a helper that has just died fails with EPIPE instead of killing the app with SIGPIPE.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        self.process = process
        launchedAt = ProcessInfo.processInfo.systemUptime
        input = stdin.fileHandleForWriting
        buffer = Data()
    }

    private func shutDownHelper() {
        // Closing stdin is how the helper learns that the app is gone; terminate covers one that is stuck.
        try? input?.close()
        input = nil
        process?.terminationHandler = nil
        if process?.isRunning == true { process?.terminate() }
        process = nil
    }

    private func helperExited() {
        if let launchedAt, ProcessInfo.processInfo.systemUptime - launchedAt >= Self.stableSeconds {
            restartDelay = Self.firstRestartDelaySeconds
        }
        launchedAt = nil
        shutDownHelper()
        healthy = false
        let hadReport = current != nil
        current = nil
        pendingSeek = nil
        failAllWaiting()
        if hadReport { notify(nil) }
        scheduleRestart()
    }

    private func scheduleRestart() {
        guard started else { return }
        let delay = restartDelay
        restartDelay = min(restartDelay * 2, Self.longestRestartDelaySeconds)
        let mine = generation
        queue.asyncAfter(deadline: .now() + delay) {
            if self.started, self.generation == mine, self.process == nil { self.launchHelper() }
        }
    }

    // MARK: Reports

    private func receive(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<newline)
            buffer.removeSubrange(buffer.startIndex...newline)
            handle(line)
        }
    }

    private struct Line: Decodable {
        var nothing: Bool?
        var id: Int?
        var ok: Bool?
        var title: String?
        var artist: String?
        var album: String?
        var duration: Double?
        var elapsed: Double?
        var timestamp: Double?
        var playbackRate: Double?
        var bundleId: String?
        var advertisement: Bool?
        var artworkId: String?
        var artwork: String?
    }

    private func handle(_ bytes: Data) {
        guard let line = try? JSONDecoder().decode(Line.self, from: bytes) else { return }
        if let id = line.id {
            answer(id: id, ok: line.ok == true)
            return
        }
        healthy = true
        if line.nothing == true || line.title == nil {
            pendingSeek = nil
            artworkCache = nil
            update(nil)
            return
        }
        // The artwork bytes come once per picture; later reports name it by id.
        var artwork: Data?
        if let id = line.artworkId {
            if let encoded = line.artwork, let decoded = Data(base64Encoded: encoded) {
                artworkCache = (id, decoded)
            }
            if artworkCache?.id == id { artwork = artworkCache?.data }
        } else {
            artworkCache = nil
        }
        update(
            NowPlaying(
                bundleID: line.bundleId, title: line.title ?? "", artist: line.artist ?? "", album: line.album ?? "",
                duration: line.duration, elapsed: line.elapsed,
                timestamp: line.timestamp.map { Date(timeIntervalSince1970: $0) }, rate: line.playbackRate ?? 0,
                artwork: artwork, artworkID: line.artworkId, isAdvertisement: line.advertisement ?? false))
    }

    private func update(_ next: NowPlaying?) {
        guard next != current else { return }
        current = next
        notify(next)
    }

    private func notify(_ value: NowPlaying?) {
        guard let onChange else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { onChange(value) } }
    }

    // MARK: Commands

    func send(_ command: MediaCommand, completion: @escaping @MainActor @Sendable (MediaResult) -> Void) {
        queue.async { self.dispatch(command, completion: completion) }
    }

    private func dispatch(_ command: MediaCommand, completion: @escaping @MainActor @Sendable (MediaResult) -> Void) {
        let now = Date()
        switch command {
        case .skip(let seconds):
            switch SkipPlanner.plan(seconds: seconds, nowPlaying: current, pending: pendingSeek, at: now) {
            case .refuse(let reason): finish(completion, .unavailable(reason))
            case .seek(let target): seek(to: target, completion: completion, now: now)
            case .skip(let interval):
                // Live: the player's own skip by an interval. No position is known to report back.
                sendThroughHelper(
                    .skip(seconds: interval), position: nil, completion: completion,
                    failed: { [self] in queue.async { self.sendLocally(.skip(seconds: interval), completion: completion) } })
            }
        case .seek(let position):
            guard let current else { return finish(completion, .unavailable("Nothing is playing")) }
            if current.isAdvertisement { return finish(completion, .unavailable("Can’t skip an ad")) }
            seek(to: max(0, position), completion: completion, now: now)
        case .togglePlayPause, .play, .pause, .next, .previous:
            sendThroughHelper(
                command, position: nil, completion: completion,
                failed: { [self] in queue.async { self.sendLocally(command, completion: completion) } })
        }
    }

    private func seek(to target: Double, completion: @escaping @MainActor @Sendable (MediaResult) -> Void, now: Date) {
        guard let current else { return finish(completion, .unavailable("Nothing is playing")) }
        pendingSeek = PendingSeek(target: target, issuedAt: now, bundleID: current.bundleID, title: current.title)
        sendThroughHelper(
            .seek(to: target), position: target, completion: completion,
            failed: { [self] in
                queue.async {
                    self.pendingSeek = nil
                    self.finish(completion, .unavailable("Couldn’t reach the player"))
                }
            })
    }

    private func sendThroughHelper(
        _ command: MediaCommand, position: Double?, completion: @escaping @MainActor @Sendable (MediaResult) -> Void,
        failed: @escaping @Sendable () -> Void
    ) {
        guard healthy, let input else { return failed() }
        let id = nextCommandID
        nextCommandID += 1
        var text = "{\"id\":\(id),\"command\":\(LocalMediaRemote.code(for: command))"
        switch command {
        case .seek(let target): text += ",\"position\":\(target)"
        case .skip(let seconds): text += ",\"interval\":\(abs(seconds))"
        default: break
        }
        text += "}\n"
        waiting[id] = Waiting(completion: completion, failed: failed, succeeded: .done(position: position))
        do {
            try input.write(contentsOf: Data(text.utf8))
        } catch {
            answer(id: id, ok: false)
            return
        }
        queue.asyncAfter(deadline: .now() + Self.answerTimeoutSeconds) { self.timedOut(id: id) }
    }

    /// No answer in time. The helper may still carry the command out, so it is not sent again from here: play or
    /// pause sent twice would change nothing at all.
    private func timedOut(id: Int) {
        guard let entry = waiting.removeValue(forKey: id) else { return }
        if case .done(let position?) = entry.succeeded, pendingSeek?.target == position { pendingSeek = nil }
        finish(entry.completion, .unavailable("The player didn’t answer"))
    }

    private func answer(id: Int, ok: Bool) {
        guard let entry = waiting.removeValue(forKey: id) else { return }
        if ok { finish(entry.completion, entry.succeeded) } else { entry.failed() }
    }

    private func failAllWaiting() {
        let all = waiting
        waiting = [:]
        for entry in all.values { entry.failed() }
    }

    /// Helper down or refused: MediaRemote from this process, then the media key.
    private func sendLocally(
        _ command: MediaCommand, completion: @escaping @MainActor @Sendable (MediaResult) -> Void
    ) {
        if LocalMediaRemote.send(command) { return finish(completion, .done(position: nil)) }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if SystemMediaKey.press(command) { return completion(.done(position: nil)) }
                completion(.unavailable(SystemMediaKey.canPost ? "Nothing is playing" : "Needs Accessibility"))
            }
        }
    }

    private func finish(_ completion: @escaping @MainActor @Sendable (MediaResult) -> Void, _ result: MediaResult) {
        DispatchQueue.main.async { MainActor.assumeIsolated { completion(result) } }
    }
}
