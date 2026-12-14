import AppKit
import CoreAudio
import CoreGraphics
import Foundation
import KenarCore
import os

let log = Logger(subsystem: "com.tavsan.kenar", category: "engine")

/// What the HUD should show.

struct EngineStatus: Sendable, Equatable {
    var running = false
    var trackpad: String?
    var surface: Surface?
    var haptics = false
    var problem: String?
}

/// A level Kenar can change, and its state when a slide began.
struct Reading: Sendable {
    var target: OutputWriter.Target?
    /// What the slide starts from: 0 for muted audio.
    var level: Double
    /// The volume scalar under a mute, so undoing a slide restores it.
    var scalar: Double
    var muted: Bool
    /// Volume only: the output is a headset, so the headphone limit applies.
    var headphones = false

    static let unavailable = Reading(target: nil, level: 0, scalar: 0, muted: false)

    static func read(_ action: EdgeAction) -> Reading {
        switch action {
        case .volume:
            guard let device = Volume.defaultOutput(), Volume.isSettable(device), let scalar = Volume.get(device)
            else { return .unavailable }
            let muted = Volume.isMuted(device)
            return Reading(
                target: .volume(device), level: muted ? 0 : scalar, scalar: scalar, muted: muted,
                headphones: Volume.isHeadphones(device))
        case .brightness:
            guard let display = Brightness.builtInDisplay(), Brightness.isSettable(display),
                let level = Brightness.get(display)
            else { return .unavailable }
            return Reading(target: .brightness(display), level: level, scalar: level, muted: false)
        case .off:
            return .unavailable
        }
    }
}

/// Writes volume and brightness off the touch thread. Each target keeps only its newest value, so a slow audio
/// write never queues stale levels behind it and never drops another target's last value.
final class OutputWriter: @unchecked Sendable {
    enum Target: Hashable, Sendable {
        case volume(AudioObjectID)
        case brightness(CGDirectDisplayID)
    }

    enum Command: Sendable {
        case level(Double)
        /// Puts back the state a slide started from.
        case restore(scalar: Double, muted: Bool)
    }

    private let queue = DispatchQueue(label: "kenar.output", qos: .userInteractive)
    private let lock = NSLock()
    private var pending: [Target: Command] = [:]
    private var draining = false
    private var muted: [AudioObjectID: Bool] = [:]

    /// Tells the writer the mute state a slide starts with, so it needs no read per write.
    func prime(_ target: Target, muted: Bool) {
        guard case .volume(let device) = target else { return }
        lock.withLock { self.muted[device] = muted }
    }

    func write(_ target: Target, _ command: Command) {
        let start = lock.withLock { () -> Bool in
            pending[target] = command
            guard !draining else { return false }
            draining = true
            return true
        }
        if start { queue.async { self.drain() } }
    }

    private func drain() {
        while true {
            let next = lock.withLock { () -> (Target, Command)? in
                guard let first = pending.first else {
                    draining = false
                    return nil
                }
                pending.removeValue(forKey: first.key)
                return (first.key, first.value)
            }
            guard let (target, command) = next else { return }
            switch (target, command) {
            case (.volume(let device), .level(let value)):
                Volume.set(device, value)
                // Reaching zero mutes like the volume keys do; any level above it unmutes.
                setMuted(device, value < 0.001)
            case (.volume(let device), .restore(let scalar, let wasMuted)):
                // Muting first keeps the old, possibly loud, level from playing for the moment between the calls.
                if wasMuted { setMuted(device, true) }
                Volume.set(device, scalar)
                if !wasMuted { setMuted(device, false) }
            case (.brightness(let display), .level(let value)), (.brightness(let display), .restore(let value, _)):
                Brightness.set(display, value)
            }
        }
    }

    private func setMuted(_ device: AudioObjectID, _ value: Bool) {
        let known = lock.withLock { muted[device] }
        guard known != value else { return }
        if known != nil || Volume.isMuted(device) != value { Volume.setMuted(device, value) }
        lock.withLock { muted[device] = value }
    }
}

/// One edge touch as the diagnostics log keeps it: the recogniser's verdict plus what the edge controls.
struct TouchRecord: Codable, Sendable {
    var verdict: EdgeVerdict
    var action: EdgeAction
    var at = Date()
}

/// Keeps the last 50 edge touches in memory and appends every one to `~/Library/Logs/Kenar/touches.jsonl`, so a
/// missed slide can be explained afterwards. Only timings and geometry are kept: no keys, apps or paths.
final class Diagnostics: @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "kenar.diagnostics", qos: .utility)
    private var ring: [TouchRecord] = []

    static var file: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/Kenar/touches.jsonl")
    }

    var recent: [TouchRecord] { lock.withLock { ring } }

    func record(_ records: [TouchRecord]) {
        lock.withLock {
            ring.append(contentsOf: records)
            if ring.count > 50 { ring.removeFirst(ring.count - 50) }
        }
        queue.async { Self.append(records) }
    }

    private static func append(_ records: [TouchRecord]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var data = Data()
        for record in records {
            guard let line = try? encoder.encode(record) else { continue }
            data.append(line)
            data.append(0x0A)
        }
        let url = file
        let manager = FileManager.default
        try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // About a thousand lines; the previous file is kept once.
        if let size = try? manager.attributesOfItem(atPath: url.path)[.size] as? Int, size > 400_000 {
            let old = url.deletingPathExtension().appendingPathExtension("1.jsonl")
            try? manager.removeItem(at: old)
            try? manager.moveItem(at: url, to: old)
        }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}

/// Glides each output towards the level the finger asks for on a 120 Hz timer: brightness on a critically damped
/// spring, volume steps on a 40 ms ramp so a 5 % jump never clicks. The timer runs only while something moves.
final class OutputSmoother: @unchecked Sendable {
    private struct Item {
        var smoother: LevelSmoother
        /// False once the slide ended; the item goes when it has settled.
        var sliding: Bool
        /// The value last sent to the output.
        var written: Double
    }

    /// Changes smaller than this (a twentieth of a percent) are not written while the glide runs: the spring's
    /// long tail would otherwise make dozens of invisible writes. The settled value is always written.
    private static let minimumStep = 0.0005

    private let writer: OutputWriter
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "kenar.smoother", qos: .userInteractive)
    private var items: [OutputWriter.Target: Item] = [:]
    private var timer: DispatchSourceTimer?
    private var last: UInt64 = 0

    init(writer: OutputWriter) { self.writer = writer }

    static func mode(for target: OutputWriter.Target) -> LevelSmoother.Mode {
        switch target {
        case .volume: .ramp(duration: 0.04)
        case .brightness: .spring(omega: 30)
        }
    }

    func begin(_ target: OutputWriter.Target, value: Double, floor: Double) {
        lock.withLock {
            // A slide that starts while the last one still glides continues from where the output is; a settled
            // item is stale (the level may have changed since), so the fresh reading wins.
            let current = items[target].flatMap { $0.smoother.isSettled ? nil : $0.smoother.value } ?? value
            items[target] = Item(
                smoother: LevelSmoother(value: current, mode: Self.mode(for: target), range: min(floor, current)...1),
                sliding: true, written: current)
        }
    }

    func retarget(_ target: OutputWriter.Target, _ level: Double) {
        lock.withLock { items[target]?.smoother.retarget(level) }
        startTimer()
    }

    func end(_ target: OutputWriter.Target) {
        lock.withLock {
            guard let item = items[target] else { return }
            // The timer removes an item only while it runs; one that has already settled goes now.
            if item.smoother.isSettled {
                items.removeValue(forKey: target)
            } else {
                items[target]?.sliding = false
            }
        }
    }

    /// Where the output is heading while it glides, so a key held down steps from the target, not from a level
    /// still on its way there.
    func target(for target: OutputWriter.Target) -> Double? {
        lock.withLock { items[target].flatMap { $0.smoother.isSettled ? nil : $0.smoother.target } }
    }

    /// True while a slide drives this output.
    func isSliding(_ target: OutputWriter.Target) -> Bool {
        lock.withLock { items[target]?.sliding == true }
    }

    /// Stops gliding at once. A write the timer issued before this goes out ahead of the caller's next write.
    func cancel(_ target: OutputWriter.Target) {
        lock.withLock { _ = items.removeValue(forKey: target) }
    }

    private func startTimer() {
        lock.withLock {
            guard timer == nil else { return }
            last = DispatchTime.now().uptimeNanoseconds
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: 1.0 / 120, leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            self.timer = timer
        }
    }

    private func tick() {
        lock.withLock {
            let now = DispatchTime.now().uptimeNanoseconds
            let dt = min(max(Double(now &- last) / 1e9, 0.001), 0.05)
            last = now
            for (target, var item) in items {
                guard !item.smoother.isSettled else {
                    if !item.sliding { items.removeValue(forKey: target) }
                    continue
                }
                let value = item.smoother.advance(by: dt)
                // Writes happen under the lock, so a cancel can never be overtaken by a write issued after it.
                if value != item.written, abs(value - item.written) >= Self.minimumStep || item.smoother.isSettled {
                    item.written = value
                    writer.write(target, .level(value))
                }
                items[target] = item
            }
            if items.values.allSatisfy({ $0.smoother.isSettled }) {
                timer?.cancel()
                timer = nil
            }
        }
    }
}

/// Reads the trackpad, recognises edge slides and turns them into volume and brightness changes.
///
/// Invariant: the pointer is frozen only while `slide` or `scrub` is set, and they change together under `lock`. The
/// watchdog also releases a frozen pointer it finds without either.
final class Engine: @unchecked Sendable {
    static let shared = Engine()

    enum Mode: Sendable {
        /// Slides change levels.
        case live
        /// Frames are only recorded for calibration; nothing changes.
        case recording
        case paused
    }

    private struct Slide {
        var action: EdgeAction
        var mapper: LevelMapper
        var reading: Reading
        /// Frame time of the previous move, in milliseconds, for the finger's speed.
        var lastMove: Double?
        /// Frame time of the first move, and the finger's net travel since (pad heights, up positive): a short,
        /// quick slide is a flick to the next stop.
        var firstMove: Double?
        var travel = 0.0
        /// The slide began in the boost or pulled against the wall: never a flick to a stop.
        var touchedBoost = false
        /// The boost snapped in during this slide; undoing the slide drops it again.
        var snapped = false
        /// Volume only: pad heights pushed past 100 %, shown as an elastic stretch that springs back.
        var pull = 0.0
        /// Seconds the first move took: the recognizer hands over the whole travel since touch-down at once.
        var leadSeconds = 1.0 / 125
        /// The boost when the slide began, so undoing the slide puts it back.
        var boostAtStart: Double?
        /// Brightness: the stroke started fast and may be a flick, which jumps straight to its stop, so its moves are
        /// not shown yet (the author, 2026-12-13: nothing in between may show).
        var hold = FlickHold()
        var holding: Bool { hold.holding }
        /// Smoothed finger speed in pad heights per second, for telling a flick at the lift.
        var fingerSpeed = 0.0
        /// Brightness: the boost drive when the slide began, put back when a held stroke turns out to be a flick.
        var driveAtStart: BoostDrive?
    }

    private let lock = NSLock()
    private var list: TrackpadList?
    private var trackpad: Trackpad?
    private var recognizer = EdgeRecognizer()
    private var swipe = BottomSwipe()
    private var topSeek = TopSeek()
    /// The top-edge seek under way: where the song stood when the finger took hold, and where it would go now.
    private struct Scrub {
        var start: Double
        var duration: Double
        var target: Double
        /// The ten-second stretch the target is in: crossing into another ticks.
        var stretch: Int
    }
    private var scrub: Scrub?
    private var seekPending: SeekDisplay?
    private var seekScheduled = false
    private var bottomTap = BottomTap()
    /// When the last bottom-edge tap lifted (system uptime): macOS may follow it with a click of its own.
    private var tapClickOwed: Double?
    /// When a click arrived while a tap was still down and was let through after the wait (system uptime): that
    /// tap's lift then owes nothing.
    private var tapClickPassed: Double?
    /// Tap to click is on in the trackpad settings; with it off a tap makes no click to take back.
    private var tapToClick = true
    /// A player is open (or a browser plays sound), so a bottom tap will send play/pause; refreshed from the main
    /// thread every couple of seconds.
    private var listening = true

    func setListening(_ value: Bool) { lock.withLock { listening = value } }
    /// Spotify is open: only then does the top edge seek (a song it reported before quitting is not there to move).
    private var spotifyRunning = false
    func setSpotifyRunning(_ value: Bool) { lock.withLock { spotifyRunning = value } }
    /// Fingers on the glass in the newest frame (lifting ones left out).
    private var fingersDown = 0
    /// When the last bottom-edge tap lifted, acted on or not (system uptime): a click let through soon after it is
    /// logged, to tell a missed tap click from a real one.
    private var lastTapAt: Double?
    /// The last brightness flick: its stop in nits, which way, and when it lifted (frame time, ms). A flick the same
    /// way soon after goes on from that stop, even while the light is still gliding there.
    /// `from` and `stop` bound where the light can be on its way: a start outside them (keys moved it) starts afresh.
    private typealias FlickMemory = (from: Double, stop: Double, direction: Double, time: Double)
    private var lastFlick: FlickMemory?
    private var settings = Settings()
    private var mode: Mode = .live
    private var slide: Slide?
    private var lastFrame: UInt64 = 0
    private var contacts: [Contact] = []
    /// Where the pointer was when the latest lone finger touched down (system uptime), so a slide or a flick made
    /// with that finger can leave the pointer where it found it.
    private var pointerAnchor: (point: CGPoint, id: Int, time: Double)?
    /// A gesture puts the pointer back only this close to where it found it: farther means something else (a mouse)
    /// moved it meanwhile.
    private static let anchorReach: CGFloat = 700
    private var recorded: [Frame] = []
    private var status = EngineStatus()
    private var watchdog: DispatchSourceTimer?

    let haptics = Haptics()
    let writer = OutputWriter()
    let smoother: OutputSmoother
    let diagnostics = Diagnostics()

    private init() { smoother = OutputSmoother(writer: writer) }

    private var hudPending: [HUDUpdate] = []
    /// The edge whose resting finger is showing the HUD before any slide.
    private var peeking: Edge?
    private var hudScheduled = false
    /// Called on the main thread with the newest HUD state.
    nonisolated(unsafe) var onHUD: (@MainActor (HUDUpdate) -> Void)?
    /// The top-edge seek for the screen and for Spotify.
    nonisolated(unsafe) var onSeek: (@MainActor (SeekDisplay) -> Void)?

    enum SeekDisplay: Sendable, Equatable {
        /// The finger stands at this position of the song.
        case scrubbing(Double)
        /// The finger lifted: go there.
        case seek(Double)
        /// Called off: the song stays at this position.
        case cancelled(Double)
    }
    /// Sets the XDR boost (0...1, nil drops it) on the main thread.
    nonisolated(unsafe) var onBoost: (@MainActor (Double?) -> Void)?
    /// The finger's side of the boost; it outlives slides, since the boost stays on after the finger lifts.
    private var drive = BoostDrive()
    /// Whether the built-in panel can boost; set from the main thread.
    private var boostAvailable = false
    /// The panel refused the boost (another app boosts it); no more snaps until the displays change.
    private var boostRefused = false
    /// Heat or a low battery turned the boost away: no snapping until this uptime, so the wall does not keep
    /// snapping into nothing.
    private var boostPausedUntil = 0.0
    /// Why the boost was last turned away, shown at the wall while it stays turned away.
    private var boostNote: String?
    /// White at the top of the normal brightness range, in nits; places the detents. Updated from the main thread.
    private var topNits = 600.0

    // MARK: Lifecycle

    @discardableResult
    func start() -> EngineStatus {
        stop()
        guard Multitouch.available, let list = TrackpadList() else {
            return lock.withLock {
                status = EngineStatus(problem: "The multitouch framework is not available on this macOS.")
                return status
            }
        }
        // The built-in trackpad first, then any other real one; virtual mirrors are already left out.
        guard let pad = list.trackpads.first(where: { $0.record.family == 109 }) ?? list.trackpads.first else {
            return lock.withLock {
                status = EngineStatus(problem: "No trackpad found.")
                return status
            }
        }
        haptics.attach(multitouchID: pad.record.multitouchID)
        let surface = Surface(widthMillimetres: pad.widthMillimetres, heightMillimetres: pad.heightMillimetres)
        lock.withLock {
            self.list = list
            trackpad = pad
            recognizer = EdgeRecognizer(thresholds: settings.thresholds, surface: surface)
            swipe = BottomSwipe(thresholds: settings.thresholds, surface: surface)
            swipe.setZone(settings.swipe.flickZone)
            topSeek = TopSeek(thresholds: settings.thresholds, surface: surface)
            topSeek.holdMilliseconds = settings.swipe.seekHold ? TopSeek().holdMilliseconds : 0
            bottomTap = BottomTap(thresholds: settings.thresholds, surface: surface)
            status = EngineStatus(
                running: true, trackpad: pad.record.product.isEmpty ? "Trackpad" : pad.record.product,
                surface: surface, haptics: haptics.isAvailable, problem: nil)
        }
        Multitouch.register?(pad.device, engineFrameCallback)
        _ = Multitouch.start?(pad.device, 0)
        startWatchdog()
        log.notice("started on family \(pad.record.family) \(pad.widthMillimetres)x\(pad.heightMillimetres) mm")
        return lock.withLock { status }
    }

    func stop() {
        let (pad, list, showing) = lock.withLock { () -> (Trackpad?, TrackpadList?, Bool) in
            let showing = slide != nil || peeking != nil
            defer {
                trackpad = nil
                self.list = nil
                slide = nil
                peeking = nil
                drive.relax()
                _ = recognizer.reset()
                swipe.reset()
                topSeek.reset()
                scrub = nil
                bottomTap.reset()
                tapClickOwed = nil
                tapClickPassed = nil
                fingersDown = 0
                status.running = false
                Pointer.release()
            }
            return (trackpad, self.list, showing)
        }
        if showing { publish(.hide(immediately: true)) }
        watchdog?.cancel()
        watchdog = nil
        if let pad {
            Multitouch.unregister?(pad.device, engineFrameCallback)
            _ = Multitouch.stop?(pad.device)
        }
        // The device array owns the devices; it goes only after they are stopped.
        withExtendedLifetime(list) {}
        haptics.detach()
    }

    var currentStatus: EngineStatus { lock.withLock { status } }

    func apply(_ settings: Settings) {
        let (interrupted, dropBoost) = lock.withLock { () -> (Bool, Bool) in
            self.settings = settings
            recognizer.thresholds = settings.thresholds
            swipe.keyQuietMilliseconds = settings.thresholds.keyQuietMilliseconds
            swipe.maximumContactSize = settings.thresholds.maxContactSize
            swipe.setZone(settings.swipe.flickZone)
            bottomTap.keyQuietMilliseconds = settings.thresholds.keyQuietMilliseconds
            bottomTap.maximumContactSize = settings.thresholds.maxContactSize
            topSeek.startBand = settings.thresholds.topBand
            topSeek.holdMilliseconds = settings.swipe.seekHold ? TopSeek().holdMilliseconds : 0
            topSeek.sideBand = settings.thresholds.band
            topSeek.maximumContactSize = settings.thresholds.maxContactSize
            // Turning the boost or the sliders off ends a boost that is on.
            var dropBoost = false
            if (!settings.brightnessBoost || !settings.enabled), drive.boost != nil {
                drive.drop()
                dropBoost = true
            }
            guard !settings.enabled else { return (false, dropBoost) }
            return (endSlide(), dropBoost)
        }
        if dropBoost { perform([.boost(nil)]) }
        if interrupted { publish(.hide(immediately: true)) }
    }

    func setMode(_ mode: Mode) {
        let ended = lock.withLock { () -> Bool in
            self.mode = mode
            recorded.removeAll()
            return endSlide()
        }
        if ended { publish(.hide(immediately: true)) }
    }

    func setBoostAvailable(_ available: Bool) {
        let dropped = lock.withLock { () -> Bool in
            boostAvailable = available
            boostRefused = false
            guard !available, drive.boost != nil else { return false }
            drive.drop()
            return true
        }
        if dropped { perform([.boost(nil)]) }
    }

    /// The boost went away on the main thread (heat, panel gone): forget it here too. `refused` means the panel
    /// would not take it, so the finger stops snapping into it.
    func boostDropped(refused: Bool = false, pause: Double = 0, note: String? = nil) {
        lock.withLock {
            drive.drop()
            boostNote = note
            if refused { boostRefused = true }
            if pause > 0 { boostPausedUntil = ProcessInfo.processInfo.systemUptime + pause }
        }
    }

    /// The boost the finger's side holds now; the main thread applies this rather than a value queued earlier, so a
    /// boost dropped in between never comes back.
    var currentBoost: Double? { lock.withLock { drive.boost } }

    /// A brightness key while the boost is on moves the boost. Returns the HUD state, or nil when the boost is off.
    /// Call on the main thread; the caller sets `Boost.shared` to the returned boost before reading its nits.
    /// The luminance of white at brightness 1, measured on the main thread.
    func setTopNits(_ nits: Double) {
        guard nits.isFinite, (100...1200).contains(nits) else { return }
        lock.withLock {
            guard abs(nits - topNits) > 1 else { return }
            topNits = nits
            // The boost detents move with the top of the range.
            drive.detents = boostDetents()
        }
    }

    /// White measured at a settled `level` of the normal range: the top follows from the measured curve.
    func observeWhite(nits: Double, level: Double) {
        guard level >= 0.5, level <= 1 else { return }
        setTopNits(nits * exp(BrightnessScale.slope * (1 - level)))
    }

    /// Brightness up pressed twice at the top of the range: the key's way through the wall. Call on the main thread;
    /// the caller sets `Boost.shared` to the returned boost.
    func snapBoostFromKey() -> (state: HUDState, boost: Double)? {
        lock.withLock { () -> (HUDState, Double)? in
            guard boostAllowed, settings.enabled, drive.boost == nil, slide == nil else { return nil }
            drive.set(boost: BoostDrive.snapLanding)
            return (brightnessState(level: 1), BoostDrive.snapLanding)
        }
    }

    /// The headphone limit for a volume reading, as a level; nil when it does not apply.
    private func volumeCap(for reading: Reading) -> Double? {
        let limit = settings.feel.headphoneLimit
        guard reading.headphones, limit > 0, limit < 100 else { return nil }
        return Double(limit) / 100
    }

    /// Runs under the lock. The stop in nits a short, quick brightness stroke goes to, or nil when it was not a
    /// flick. Stops: the minimum, 200, 400 and the top; past the top, when the boost may be used, 800 to 1400 by 200
    /// and the peak. A flick the same way soon after the last goes on from that one's stop, even while the light is
    /// still gliding there.
    private func flickStop(_ current: Slide, after previous: FlickMemory?, at time: Double) -> Double? {
        guard settings.feel.magnets, let first = current.firstMove, current.travel != 0 else { return nil }
        let height = Surface.macBookPro14.heightMillimetres
        let millimetres = abs(current.travel) * height
        let ms = time - first
        let gap = current.lastMove.map { time - $0 } ?? .infinity
        let detail = "\(Int(millimetres.rounded())) mm in \(Int(ms)) ms, \(Int(current.fingerSpeed * height)) mm/s at lift"
        let short = abs(current.travel) <= FlickHold.limit(at: ms)
        guard ms <= FlickHold.milliseconds, short, gap <= 30, current.fingerSpeed >= BoostDrive.captureSpeed else {
            if ms <= 400, abs(current.travel) <= FlickHold.quickTravel * 1.3 {
                let why = ms > FlickHold.milliseconds ? "slow" : !short ? "long" : "stopped before lifting"
                log.info("brightness flick not taken (\(why, privacy: .public)): \(detail, privacy: .public)")
            }
            return nil
        }
        let direction: Double = current.travel > 0 ? 1 : -1
        var start = current.boostAtStart.map { BoostScale.nits(at: $0, base: topNits) }
            ?? BrightnessScale.nits(at: current.mapper.startLevel, top: topNits)
        if let previous, previous.direction == direction, time - previous.time <= 1500 {
            let tolerance = max(4, start * 0.02)
            let low = min(previous.from, previous.stop) - tolerance
            let high = max(previous.from, previous.stop) + tolerance
            if (low...high).contains(start) { start = previous.stop }
        }
        let floor = BrightnessScale.nits(at: current.mapper.floor, top: topNits)
        guard
            let stop = BrightnessFlick.next(
                from: start, towards: direction, floor: floor, top: topNits, peak: boostAllowed ? BoostScale.peak : nil)
        else {
            log.info("brightness flick not taken (no stop that way): \(detail, privacy: .public)")
            return nil
        }
        lastFlick = (start, stop, direction, time)
        log.info(
            "brightness flick: \(Int(start.rounded())) to \(Int(stop.rounded())) nits, \(detail, privacy: .public)")
        return stop
    }

    /// Runs under the lock after a brightness move. A stroke whose first moves are fast may be a flick, which jumps
    /// straight to the next stop: until it lifts as one, or outgrows one, its moves change nothing on screen.
    private func holdingFlick(_ effects: [Effect], delta: Double, previousMove: Double?, at time: Double) -> [Effect] {
        guard var current = slide else { return effects }
        let up = settings.edges.inverted ? -delta : delta
        let dt = previousMove.map { min(max((time - $0) / 1000, 0.002), 0.05) } ?? current.leadSeconds
        current.fingerSpeed += (1 - exp(-dt / 0.03)) * (abs(up) / dt - current.fingerSpeed)
        let age = time - (current.firstMove ?? time)
        let step = current.hold.move(
            distance: up, seconds: dt, age: age, travel: current.travel, enabled: settings.feel.magnets)
        slide = current
        switch step {
        case .show: return effects
        case .hold: return []
        case .release: return catchUp(current)  // too long or too slow for a flick: carry on as a slide
        }
    }

    /// Runs under the lock on every frame. A held stroke whose finger stopped sends no moves; once it is past a
    /// flick's time it can no longer be one, and is shown where it got to.
    private func releaseOverdueHold(at time: Double) -> [Effect] {
        guard var current = slide, current.holding, let first = current.firstMove,
            time - first > FlickHold.milliseconds
        else { return [] }
        current.hold.release()
        slide = current
        return catchUp(current)
    }

    /// The state a held stroke reached, shown at once when it turns out not to be a flick.
    private func catchUp(_ current: Slide) -> [Effect] {
        guard let target = current.reading.target else { return [] }
        var effects: [Effect] = [.glide(target, current.mapper.level)]
        if drive.boost != current.boostAtStart {
            effects.append(.boost(drive.boost))
            if settings.feedback.haptics, current.boostAtStart == nil { effects.append(.haptic(.limit)) }
        }
        effects.append(.hud(.show(brightnessState(level: current.mapper.level))))
        return effects
    }

    /// Runs under the lock when a brightness slide lifts. A flick goes straight to its stop; a stroke held as a
    /// possible flick shows where it got to; a finger still gliding towards a detent lands on it; the boost keeps
    /// its place and an unfinished pull springs back.
    private func endBrightness(_ current: Slide, after previous: FlickMemory?, at time: Double) -> [Effect] {
        let hide = Effect.hud(.hide(immediately: false))
        guard let target = current.reading.target else {
            drive.relax()
            return [hide]
        }
        let haptics = settings.feedback.haptics
        if let stop = flickStop(current, after: previous, at: time) {
            // What a held stroke did to the boost was never shown: start again from the slide's beginning.
            if current.holding, let start = current.driveAtStart { drive = start }
            drive.relax()
            var effects: [Effect] = []
            let level: Double
            if stop > topNits * 1.001 {
                let entering = drive.boost == nil
                drive.set(boost: BoostScale.fraction(forNits: stop, base: topNits) ?? 1)
                level = 1
                effects += [.glide(target, level), .settle(target), .boost(drive.boost)]
                if haptics { effects.append(.haptic(entering ? .limit : .mark)) }
            } else {
                let leaving = drive.boost != nil
                if leaving { drive.drop() }
                level = stop >= topNits * 0.999
                    ? 1 : min(max(BrightnessScale.level(forNits: stop, top: topNits), current.mapper.floor), 1)
                effects += [.glide(target, level), .settle(target)]
                if leaving { effects.append(.boost(nil)) }
                if haptics { effects.append(.haptic(.mark)) }
            }
            var state = brightnessState(level: level)
            state.nits = stop
            return effects + [.hud(.show(state)), hide]
        }
        var effects: [Effect] = current.holding ? catchUp(current) : []
        // A finger still gliding towards a detent as it lifts lands on it.
        if drive.boost == nil, drive.pull == 0, let last = current.lastMove, time - last <= 30,
            let point = current.mapper.landing()
        {
            effects += [.glide(target, point), .hud(.show(brightnessState(level: point)))]
            if haptics { effects.append(.haptic(.mark)) }
        }
        effects.append(.settle(target))
        if drive.pull > 0 || drive.boost != nil {
            // An unfinished pull springs back; a boost shows its final level once more before the HUD goes.
            drive.relax()
            effects.append(.hud(.show(brightnessState(level: current.mapper.level))))
        }
        effects.append(hide)
        return effects
    }

    /// Brightness detents as levels for the current top-of-range luminance.
    private func brightnessMagnet(floor: Double) -> Magnet? {
        guard settings.feel.magnets else { return nil }
        let points = settings.feel.brightnessDetents
            .map { BrightnessScale.level(forNits: Double($0), top: topNits) }
            .filter { $0 > floor + 0.01 && $0 < 0.995 }
        return points.isEmpty ? nil : Magnet(points: points)
    }

    /// Boost detents as boost positions, the bottom included.
    private func boostDetents() -> [Double] {
        guard settings.feel.magnets else { return [] }
        return [0] + settings.feel.boostDetents.compactMap { BoostScale.fraction(forNits: Double($0), base: topNits) }
    }

    func nudgeBoost(by step: Double) -> (state: HUDState, boost: Double?)? {
        lock.withLock { () -> (HUDState, Double?)? in
            guard let boost = drive.boost, settings.brightnessBoost, settings.enabled else { return nil }
            let next = boost + step
            if next < 0 { drive.drop() } else { drive.set(boost: next) }
            return (brightnessState(level: 1), drive.boost)
        }
    }

    /// A brightness HUD state carrying the boost's stretch and position. Call with the lock held.
    private func brightnessState(level: Double, phase: HUDState.Phase = .adjusting) -> HUDState {
        var state = HUDState(action: .brightness, level: level, phase: phase, stretch: drive.stretch, boost: drive.boost)
        if drive.boost == nil, level >= 0.999, let note = boostNote, settings.brightnessBoost, boostAvailable,
            boostRefused || ProcessInfo.processInfo.systemUptime < boostPausedUntil
        {
            state.note = note
        }
        // On a detent the reading is the detent's own number, not the live sensor's near miss.
        if settings.feel.magnets {
            if let boost = drive.boost {
                state.nits = settings.feel.boostDetents.map(Double.init).first {
                    abs((BoostScale.fraction(forNits: $0, base: topNits) ?? -1) - boost) < 1e-6
                }
            } else {
                state.nits = settings.feel.brightnessDetents.map(Double.init).first {
                    abs(BrightnessScale.level(forNits: $0, top: topNits) - level) < 1e-6
                }
            }
        }
        return state
    }

    private var boostAllowed: Bool {
        boostAvailable && !boostRefused && settings.brightnessBoost
            && ProcessInfo.processInfo.systemUptime >= boostPausedUntil
    }

    /// Drops any slide and frees the pointer. Call with the lock held; returns whether a slide or a peek was showing
    /// the HUD.
    private func endSlide() -> Bool {
        let wasActive = slide != nil || peeking != nil
        lastFlick = nil
        // A held stroke showed nothing: the boost is where it was when the slide began.
        if let current = slide, current.holding, let start = current.driveAtStart { drive = start }
        if let target = slide?.reading.target { smoother.end(target) }
        _ = recognizer.reset()
        slide = nil
        peeking = nil
        topSeek.reset()
        scrub = nil
        drive.relax()
        Pointer.release()
        return wasActive
    }

    /// Contacts of the newest frame, for the live trackpad drawing.
    var liveContacts: [Contact] { lock.withLock { contacts } }

    /// Frames recorded since the last call, in recording mode.
    func drainRecorded() -> [Frame] {
        lock.withLock {
            defer { recorded.removeAll(keepingCapacity: true) }
            return recorded
        }
    }

    // MARK: Frames

    fileprivate func receive(device: MTDevice?, touches: UnsafeMutableRawPointer?, count: Int32, timestamp: Double) {
        var list: [Contact] = []
        if let touches, count > 0 {
            for index in 0..<Int(count) {
                let touch = RawTouch(UnsafeRawPointer(touches), index: index)
                guard touch.isTouching else { continue }
                list.append(
                    Contact(
                        id: Int(touch.identifier), x: Double(touch.x), y: Double(touch.y), size: Double(touch.size),
                        fingerID: Int(touch.fingerID),
                        elongation: touch.minor > 0 ? Double(touch.major / touch.minor) : 1,
                        lifting: touch.state >= 5))
            }
        }
        let needsFrame = lock.withLock { () -> Bool in
            guard let trackpad, device.map({ UInt(bitPattern: $0) }) == trackpad.key else { return false }
            lastFrame = DispatchTime.now().uptimeNanoseconds
            let before = Set(contacts.map(\.id))
            contacts = list
            fingersDown = list.count { !$0.lifting }
            // A lone finger landing: remember where the pointer is.
            if fingersDown == 1, let landing = list.first(where: { !$0.lifting && !before.contains($0.id) }),
                let point = Pointer.location
            {
                pointerAnchor = (point, landing.id, ProcessInfo.processInfo.systemUptime)
            }
            return mode == .recording || (mode == .live && settings.enabled)
        }
        guard needsFrame else { return }
        let frame = Frame(
            time: timestamp * 1000, contacts: list,
            buttonDown: CGEventSource.buttonState(.hidSystemState, button: .left),
            sinceKeyPress: CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) * 1000)

        var overdue: [Effect] = []
        let (events, swiped, tapped, seeking) = lock.withLock {
            () -> ([EdgeEvent], SwipeVerdict?, TapVerdict?, [SeekEvent]) in
            switch mode {
            case .paused:
                return ([], nil, nil, [])
            case .recording:
                if recorded.count < 200_000 { recorded.append(frame) }
                return ([], nil, nil, [])
            case .live:
                guard settings.enabled else { return ([], nil, nil, []) }
                let events = recognizer.feed(frame)
                overdue = releaseOverdueHold(at: frame.time)
                // Fed every frame, like the bottom swipe, so it always knows which touches are new.
                let seeking = topSeek.feed(frame, sliding: recognizer.isActive || slide != nil)
                // Fed every frame so it always knows which touches are new; the setting only decides what is sent.
                let swiped = swipe.feed(frame, sliding: recognizer.isActive || slide != nil)
                let tapped = settings.swipe.taps ? bottomTap.feed(frame, sliding: recognizer.isActive || slide != nil) : nil
                if let tapped {
                    let now = ProcessInfo.processInfo.systemUptime
                    lastTapAt = now
                    if let passed = tapClickPassed, now - passed < 0.5 {
                        tapClickPassed = nil
                    } else if tapToClick, tapped.rejection == nil, listening {
                        // Only a tap that will play or pause owes its click; any other keeps it as an ordinary click.
                        tapClickOwed = now
                    }
                }
                let verdicts = recognizer.drainVerdicts()
                if !verdicts.isEmpty {
                    diagnostics.record(verdicts.map { verdict in
                        TouchRecord(verdict: verdict, action: settings.edges.action(for: verdict.edge))
                    })
                }
                return (events, swiped, tapped, seeking)
            }
        }
        if let swiped { take(swiped) }
        if let tapped { take(tapped) }
        for event in seeking { take(event) }
        if !overdue.isEmpty { perform(overdue) }
        guard !events.isEmpty else { return }

        var effects: [Effect] = []
        for event in events {
            if case .began(let edge) = event {
                let action = lock.withLock { settings.edges.action(for: edge) }
                guard action != .off else { continue }
                // Audio and display reads are IPC; they run without the lock so the UI never waits on them.
                let reading = Reading.read(action)
                effects += lock.withLock { begin(edge, action: action, reading: reading) }
            } else if case .touched(let edge) = event {
                let action = lock.withLock {
                    mode == .live && settings.enabled && settings.appearance.showOnTouch && slide == nil
                        ? settings.edges.action(for: edge) : .off
                }
                guard action != .off else { continue }
                let reading = Reading.read(action)
                effects += lock.withLock { () -> [Effect] in
                    // A slide that began meanwhile shows its own level.
                    guard slide == nil else { return [] }
                    peeking = edge
                    var state = HUDState(
                        action: action, level: reading.level, muted: reading.muted,
                        available: reading.target != nil, phase: .peek)
                    if action == .brightness, drive.boost != nil {
                        state = brightnessState(level: reading.level, phase: .peek)
                    }
                    return [.hud(.show(state))]
                }
            } else {
                effects += lock.withLock { handle(event, at: frame.time) }
            }
        }
        perform(effects)
    }

    private enum Effect {
        case write(OutputWriter.Target, OutputWriter.Command)
        case begin(OutputWriter.Target, value: Double, floor: Double)
        case glide(OutputWriter.Target, Double)
        case settle(OutputWriter.Target)
        case stopGlide(OutputWriter.Target)
        case prime(OutputWriter.Target, muted: Bool)
        case haptic(Haptics.Cue)
        case hud(HUDUpdate)
        case boost(Double?)
    }

    /// Runs under the lock. Installs the slide and freezes the pointer together, unless the slide was cut short
    /// while the levels were being read.
    private func begin(_ edge: Edge, action: EdgeAction, reading: Reading) -> [Effect] {
        guard mode == .live, settings.enabled, recognizer.activeEdge == edge, slide == nil else { return [] }
        // Volume moves in 5 % steps; brightness follows the finger continuously with detent ticks.
        let floor = min(settings.minimumBrightness, reading.level)
        let magnet = action == .brightness ? brightnessMagnet(floor: floor) : nil
        let mapper = action == .volume
            ? LevelMapper(
                start: reading.level, sensitivity: settings.edges.sensitivity, inverted: settings.edges.inverted,
                detentPercent: 0, floor: 0, step: 0.05, acceleration: .volume, ceiling: volumeCap(for: reading) ?? 1)
            : LevelMapper(
                start: reading.level, sensitivity: settings.edges.sensitivity, inverted: settings.edges.inverted,
                detentPercent: settings.feel.magnets ? 0 : settings.feedback.detentPercent,
                floor: settings.minimumBrightness,
                acceleration: .brightness, magnet: magnet)
        if action == .brightness {
            // Only a slide that starts at the wall (or in the boost) can go through it.
            drive.armed = reading.level >= 0.999 || drive.boost != nil
            drive.detents = boostDetents()
        }
        slide = Slide(action: action, mapper: mapper, reading: reading)
        slide?.touchedBoost = action == .brightness && drive.boost != nil
        slide?.boostAtStart = action == .brightness ? drive.boost : nil
        slide?.leadSeconds = min(max(recognizer.activationLead / 1000, 1.0 / 125), 1)
        peeking = nil
        drive.relax()
        if action == .brightness { slide?.driveAtStart = drive }
        Pointer.freeze(returningTo: anchor(for: recognizer.activeID, within: 3, why: "slide"))
        var effects: [Effect] = []
        if let target = reading.target {
            effects.append(.prime(target, muted: reading.muted))
            effects.append(.begin(target, value: reading.level, floor: mapper.floor))
            if settings.feedback.haptics, settings.feedback.tickOnStart { effects.append(.haptic(.start)) }
        }
        var state = HUDState(
            action: action, level: reading.level, muted: reading.muted, available: reading.target != nil)
        if action == .brightness, drive.boost != nil { state = brightnessState(level: reading.level) }
        effects.append(.hud(.show(state)))
        return effects
    }

    /// Runs under the lock: one move of the running slide, its effects not yet held back for a possible flick.
    private func moveSlide(_ delta: Double, at time: Double) -> [Effect] {
        var delta = delta
        guard var current = slide, let target = current.reading.target else { return [] }
        var effects: [Effect] = []
        let up = settings.edges.inverted ? -delta : delta
        if current.firstMove == nil { current.firstMove = time }
        current.travel += up
        let moveSeconds = current.lastMove.map { min(max((time - $0) / 1000, 0.002), 0.05) } ?? current.leadSeconds
        // Past 100 % volume the finger pulls against an elastic limit; it springs back and never goes further.
        if current.action == .volume,
            current.pull > 0 || (current.mapper.level >= current.mapper.ceiling - 0.001 && up > 0)
        {
            let speed = abs(up) / moveSeconds
            let next = current.pull
                + (up > 0 ? up * BoostDrive.resistance(speed: speed, limit: BoostDrive.pullSpeed, floor: 0.15) : up)
            current.pull = max(next, 0)
            if next >= 0 {
                current.lastMove = time
                slide = current
                var state = HUDState(action: .volume, level: current.mapper.level)
                // A headphone limit gives a little, like the brightness wall; the top of the range gives fully.
                let scale = current.mapper.ceiling < 1 ? BoostDrive.unarmedStretch : 1
                state.stretch = BoostDrive.elastic(current.pull) * scale
                state.cap = current.mapper.ceiling < 1 ? current.mapper.ceiling : nil
                return [.hud(.show(state))]
            }
            delta = settings.edges.inverted ? -next : next
        }
        // Past the top of the brightness range the finger pulls into the boost instead of the normal level.
        if current.action == .brightness, boostAllowed,
            drive.claims(up: up, levelAtTop: current.mapper.level >= 0.999)
        {
            current.touchedBoost = true
            let haptic = settings.feedback.haptics
            switch drive.push(up, dt: moveSeconds) {
            case .stretching(let crossedHalf):
                if haptic, crossedHalf { effects.append(.haptic(.detent)) }
            case .snapped:
                current.snapped = true
                effects.append(.boost(drive.boost))
                if haptic { effects.append(.haptic(.limit)) }
            case .boosting:
                effects.append(.boost(drive.boost))
            case .caught:
                effects.append(.boost(drive.boost))
                if haptic { effects.append(.haptic(.mark)) }
            case .holding:
                break
            case .reachedPeak:
                effects.append(.boost(1))
                if haptic { effects.append(.haptic(.limit)) }
            case .released(let rest, let droppedBoost):
                if droppedBoost {
                    effects.append(.boost(nil))
                    if haptic { effects.append(.haptic(.mark)) }
                }
                delta = settings.edges.inverted ? -rest : rest
            }
            effects.append(.hud(.show(brightnessState(level: current.mapper.level))))
            guard delta != 0, drive.boost == nil, drive.pull == 0 else {
                current.lastMove = time
                slide = current
                return effects
            }
        }
        let before = current.mapper.level
        let dt = current.lastMove.map { min(max((time - $0) / 1000, 0.002), 0.05) } ?? current.leadSeconds
        current.lastMove = time
        let tick = current.mapper.apply(delta, dt: dt)
        slide = current
        let level = current.mapper.level
        guard level != before else { return effects }
        var volumeState = HUDState(action: current.action, level: level, muted: level < 0.001)
        volumeState.cap = current.mapper.ceiling < 1 ? current.mapper.ceiling : nil
        // The HUD shows where the finger is going; the output glides there.
        effects += [
            .glide(target, level),
            .hud(.show(current.action == .brightness ? brightnessState(level: level) : volumeState)),
        ]
        if settings.feedback.haptics, let tick {
            switch tick {
            case .limit: effects.append(.haptic(.limit))
            case .mark: effects.append(.haptic(.mark))
            case .detent: effects.append(.haptic(.detent))
            }
        }
        return effects
    }

    /// Runs under the lock; side effects other than the pointer are returned and performed after it is released.
    private func handle(_ event: EdgeEvent, at time: Double) -> [Effect] {
        switch event {
        case .began, .touched:
            return []

        case .released(let edge):
            // Only the peek's own HUD closes; a slide that began from another touch keeps it.
            guard peeking == edge, slide == nil else { return [] }
            peeking = nil
            return [.hud(.hide(immediately: false))]

        case .moved(_, let delta):
            let previousMove = slide?.lastMove
            let effects = moveSlide(delta, at: time)
            guard slide?.action == .brightness else { return effects }
            return holdingFlick(effects, delta: delta, previousMove: previousMove, at: time)

        case .ended:
            guard let current = slide else { return [] }
            slide = nil
            Pointer.release()
            var effects: [Effect] = [.hud(.hide(immediately: false))]
            if let target = current.reading.target { effects.insert(.settle(target), at: 0) }
            let previousFlick = lastFlick
            lastFlick = nil
            if current.action == .brightness {
                let gap = current.lastMove.map { Int(time - $0) } ?? -1
                let ms = current.firstMove.map { Int(time - $0) } ?? -1
                let mm = abs(current.travel) * Surface.macBookPro14.heightMillimetres
                let speed = current.fingerSpeed * Surface.macBookPro14.heightMillimetres
                let line = String(
                    format: "brightness slide ended: %.1f mm in %d ms, %.0f mm/s, last move %d ms ago, pull %.3f, boost %@, touched boost %@, held %@",
                    mm, ms, speed, gap, drive.pull, drive.boost == nil ? "off" : "on", current.touchedBoost ? "yes" : "no",
                    current.holding ? "yes" : "no")
                log.info("\(line, privacy: .public)")
            }
            if current.action == .brightness { return endBrightness(current, after: previousFlick, at: time) }
            if current.action == .volume, current.pull > 0 {
                effects.insert(
                    .hud(.show(HUDState(action: .volume, level: current.mapper.level))), at: effects.count - 1)
            }
            return effects

        case .cancelled(_, let revert):
            guard let current = slide else { return [] }
            slide = nil
            lastFlick = nil
            Pointer.release()
            if current.holding, let start = current.driveAtStart { drive = start }
            drive.relax()
            var effects: [Effect] = [.hud(.hide(immediately: true))]
            // Undoing the slide puts the boost back as it was: dropped if it snapped in, back on (and back in place)
            // if the slide moved it or took it away.
            if revert, current.action == .brightness, drive.boost != current.boostAtStart {
                if let start = current.boostAtStart {
                    drive.set(boost: start)
                } else {
                    drive.drop()
                }
                effects.insert(.boost(current.boostAtStart), at: 0)
            }
            guard let target = current.reading.target else { return effects }
            // Restored whenever the slide is undone, even if the level came back to where it started: a muted
            // output was unmuted by the first step, and a mapper level of 0 stands for any scalar while muted.
            if revert {
                effects.insert(contentsOf: [
                    .stopGlide(target),
                    .write(target, .restore(scalar: current.reading.scalar, muted: current.reading.muted)),
                ], at: 0)
            } else {
                effects.insert(.settle(target), at: 0)
            }
            return effects
        }
    }

    /// A left mouse-down arrived (on the click guard's thread). True when it is the click macOS made of a bottom-edge
    /// tap, which Kenar takes back. A finger still down and shaped like a tap may be lifting right now: its lift is
    /// waited for, briefly. A physical press keeps the finger down past the wait and is let through.
    func claimTapClick() -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.045
        while true {
            let now = ProcessInfo.processInfo.systemUptime
            // Never wait on the lock past the deadline: every click on the Mac passes through here.
            guard lock.try() else {
                if now >= deadline { return false }
                usleep(2000)
                continue
            }
            var owed = false
            var holding = false
            if let at = tapClickOwed {
                tapClickOwed = nil
                // A finger on the glass means a press: a tap's click comes after the finger has left.
                owed = now - at < 0.15 && fingersDown == 0
            }
            if !owed {
                holding =
                    mode == .live && settings.enabled && settings.swipe.taps && tapToClick && bottomTap.isHoldingTap
                if holding && now >= deadline { tapClickPassed = now }
            }
            let sinceTap = lastTapAt.map { now - $0 }
            let fingers = fingersDown
            lock.unlock()
            if owed { return true }
            if !holding || now >= deadline {
                if let sinceTap, sinceTap < 0.6 {
                    log.info(
                        "let a click through \(Int(sinceTap * 1000)) ms after a bottom tap (fingers down \(fingers), waited out \(holding))"
                    )
                }
                return false
            }
            usleep(2000)
        }
    }

    /// The trackpad's tap to click setting, read now and then by the click guard.
    func setTapToClick(_ on: Bool) {
        lock.withLock {
            tapToClick = on
            if !on { tapClickOwed = nil }
        }
    }

    /// A tap on the bottom edge lifted: previous, play or pause, next.
    /// The top-edge seek: the pointer holds still while the finger moves through the song, the card follows it, and
    /// lifting sends Spotify there.
    private func take(_ event: SeekEvent) {
        switch event {
        case .armed:
            // The light tick that says a sideways slide now seeks; only when it would.
            let ready = lock.withLock {
                mode == .live && settings.enabled && settings.swipe.seek && spotifyRunning && slide == nil
                    && scrub == nil && settings.feedback.haptics
            }
            guard ready, NowPlaying.snapshot.withLock({ $0 }) != nil else { return }
            perform([.haptic(.detent)])
        case .began:
            let started = lock.withLock { () -> Scrub? in
                guard mode == .live, settings.enabled, settings.swipe.seek, spotifyRunning, slide == nil, scrub == nil
                else {
                    topSeek.abandon()
                    return nil
                }
                guard let song = NowPlaying.snapshot.withLock({ $0 }), song.duration > 1 else {
                    topSeek.abandon()
                    log.info("top seek: no song known from Spotify yet")
                    return nil
                }
                let start = song.position(at: ProcessInfo.processInfo.systemUptime)
                let started = Scrub(start: start, duration: song.duration, target: start, stretch: Int(start / 10))
                scrub = started
                Pointer.freeze(returningTo: anchor(for: topSeek.activeID, within: 3, why: "seek"))
                return started
            }
            guard let started else { return }
            if lock.withLock({ settings.feedback.haptics }) { perform([.haptic(.start)]) }
            publishSeek(.scrubbing(started.start))
        case .moved(let millimetres):
            let (target, cue) = lock.withLock { () -> (Double?, Haptics.Cue?) in
                guard var current = scrub else { return (nil, nil) }
                let end = max(current.duration - 1, 0)
                let target = min(
                    max(current.start + TopSeek.seconds(forMillimetres: millimetres, duration: current.duration), 0),
                    end)
                let stretch = Int(target / 10)
                var cue: Haptics.Cue?
                if stretch != current.stretch || (target != current.target && (target == 0 || target == end)) {
                    cue = target == 0 || target == end ? .limit : .detent
                }
                current.stretch = stretch
                current.target = target
                scrub = current
                return (target, settings.feedback.haptics ? cue : nil)
            }
            guard let target else { return }
            if let cue { perform([.haptic(cue)]) }
            publishSeek(.scrubbing(target))
        case .ended(let millimetres):
            let finished = lock.withLock { () -> Scrub? in
                guard let current = scrub else { return nil }
                scrub = nil
                Pointer.release()
                return current
            }
            guard let finished else { return }
            log.info(
                "top seek: \(String(format: "%.1f s to %.1f s, %.0f mm", finished.start, finished.target, millimetres), privacy: .public)"
            )
            publishSeek(.seek(finished.target))
        case .cancelled:
            let dropped = lock.withLock { () -> Scrub? in
                let current = scrub
                scrub = nil
                if current != nil { Pointer.release() }
                return current
            }
            guard let dropped else { return }
            log.info("top seek called off, the song stays at \(String(format: "%.1f s", dropped.start), privacy: .public)")
            publishSeek(.cancelled(dropped.start))
        case .passed(let rejection, let millimetres, let landed):
            log.info(
                "top seek not taken (\(rejection.rawValue, privacy: .public)): \(String(format: "%.0f mm sideways, landed %.1f mm from the top", millimetres, landed), privacy: .public)"
            )
        }
    }

    /// Hands the newest seek view to the main thread, at most one hop at a time: frames come faster than the screen.
    private func publishSeek(_ display: SeekDisplay) {
        let schedule = lock.withLock { () -> Bool in
            // The newest position replaces an older one; it never overwrites a lift or a cancel still on its way.
            switch (display, seekPending) {
            case (.scrubbing, .seek?), (.scrubbing, .cancelled?): break
            default: seekPending = display
            }
            guard !seekScheduled else { return false }
            seekScheduled = true
            return true
        }
        guard schedule else { return }
        DispatchQueue.main.async {
            let display = self.lock.withLock { () -> SeekDisplay? in
                defer {
                    self.seekPending = nil
                    self.seekScheduled = false
                }
                return self.seekPending
            }
            MainActor.assumeIsolated {
                if let display { self.onSeek?(display) }
            }
        }
    }

    private func take(_ verdict: TapVerdict) {
        let (command, spotifyDirect) = lock.withLock {
            (settings.swipe.command(for: verdict.zone), settings.swipe.spotifyDirect)
        }
        let detail = String(
            format: "%@ third, %.0f ms, %.1f mm", verdict.zone.rawValue, verdict.milliseconds,
            verdict.movementMillimetres)
        if let rejection = verdict.rejection {
            log.info("bottom tap not taken (\(rejection.rawValue, privacy: .public)): \(detail, privacy: .public)")
            return
        }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard Media.hasListener(spotifyDirect: spotifyDirect) else {
                    log.info("bottom tap with nothing playing, not sent: \(detail, privacy: .public)")
                    return
                }
                guard Media.send(command, spotifyDirect: spotifyDirect) else {
                    log.info("bottom tap dropped while Spotify is answering: \(detail, privacy: .public)")
                    return
                }
                self.perform([.haptic(.mark)])
                log.info("bottom tap: \(command.rawValue, privacy: .public), \(detail, privacy: .public)")
            }
        }
    }

    /// A bottom-edge touch lifted. Every one that moved sideways is logged, so the rule can be tuned from real use.
    private func take(_ verdict: SwipeVerdict) {
        let (enabled, command, spotifyDirect) = lock.withLock {
            (settings.swipe.enabled, settings.swipe.command(for: verdict.direction), settings.swipe.spotifyDirect)
        }
        guard enabled else { return }
        let detail = String(
            format: "%@ %.0f mm in %.0f ms, %.0f mm/s at lift, from %.0f mm up", verdict.direction.rawValue,
            verdict.travelMillimetres, verdict.milliseconds, verdict.liftSpeed, verdict.startMillimetres)
        if let rejection = verdict.rejection {
            log.info("bottom flick not taken (\(rejection.rawValue, privacy: .public)): \(detail, privacy: .public)")
            return
        }
        let side: Double = verdict.direction == .right ? 1 : -1
        // The flick moved the pointer as it went; it ends where it started.
        if let point = lock.withLock({ anchor(for: nil, within: verdict.milliseconds / 1000 + 0.3, why: "flick") }) {
            Pointer.putBack(point)
        }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard Media.hasListener(spotifyDirect: spotifyDirect) else {
                    log.info("bottom flick with nothing playing, not sent: \(detail, privacy: .public)")
                    return
                }
                guard Media.send(command, spotifyDirect: spotifyDirect, side: side) else {
                    log.info("bottom flick dropped while Spotify is answering: \(detail, privacy: .public)")
                    return
                }
                self.perform([.haptic(.mark)])
                log.info("bottom flick: \(command.rawValue, privacy: .public) track, \(detail, privacy: .public)")
            }
        }
    }

    /// The pointer's place when the finger `id` (any lone finger with nil) touched down, if that was at most
    /// `seconds` ago and the pointer is still near it. Used once. Call with the lock held.
    private func anchor(for id: Int?, within seconds: Double, why: StaticString) -> CGPoint? {
        guard let anchor = pointerAnchor, id == nil || anchor.id == id,
            ProcessInfo.processInfo.systemUptime - anchor.time <= seconds,
            let now = Pointer.location
        else { return nil }
        let distance = hypot(now.x - anchor.point.x, now.y - anchor.point.y)
        guard distance <= Self.anchorReach else {
            log.info("pointer left where it is (\(why, privacy: .public)): \(Int(distance)) pt away")
            return nil
        }
        pointerAnchor = nil
        log.info("pointer put back (\(why, privacy: .public)): \(Int(distance)) pt")
        return anchor.point
    }

    private func perform(_ effects: [Effect]) {
        guard !effects.isEmpty else { return }
        let strength = lock.withLock { settings.feedback.strength }
        for effect in effects {
            switch effect {
            case .write(let target, let command): writer.write(target, command)
            case .begin(let target, let value, let floor): smoother.begin(target, value: value, floor: floor)
            case .glide(let target, let level): smoother.retarget(target, level)
            case .settle(let target): smoother.end(target)
            case .stopGlide(let target): smoother.cancel(target)
            case .prime(let target, let muted): writer.prime(target, muted: muted)
            case .haptic(let cue): haptics.play(cue, strength: strength)
            case .hud(let update): publish(update)
            case .boost(let value):
                DispatchQueue.main.async { MainActor.assumeIsolated { self.onBoost?(value) } }
            }
        }
    }

    /// Coalesces HUD updates so the main thread draws at most one per runloop turn. Never call with the lock held.
    /// Hands HUD updates to the main thread, at most one batch in flight. A newer show replaces a show still waiting,
    /// but a show and the hide after it both go out in order, so the HUD never closes without its last level.
    private func publish(_ update: HUDUpdate) {
        let schedule = lock.withLock { () -> Bool in
            if case .show = update, case .show? = hudPending.last {
                hudPending[hudPending.count - 1] = update
            } else {
                hudPending.append(update)
                if hudPending.count > 4 { hudPending.removeFirst(hudPending.count - 4) }
            }
            guard !hudScheduled else { return false }
            hudScheduled = true
            return true
        }
        guard schedule else { return }
        DispatchQueue.main.async {
            let batch = self.lock.withLock { () -> [HUDUpdate] in
                defer {
                    self.hudPending = []
                    self.hudScheduled = false
                }
                return self.hudPending
            }
            MainActor.assumeIsolated {
                for update in batch {
                    let delivered: HUDUpdate =
                        if case .show(let state) = update { .show(state.withLiveNits()) } else { update }
                    self.onHUD?(delivered)
                }
            }
        }
    }


    /// Frames stop arriving when the trackpad sleeps or the device goes away mid-touch; neither the pointer nor the
    /// recognizer may stay stuck then.
    private func startWatchdog() {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let hadSlide = self.lock.withLock { () -> Bool in
                if self.slide == nil, self.scrub == nil, Pointer.isFrozen { Pointer.release() }
                if self.scrub != nil, DispatchTime.now().uptimeNanoseconds &- self.lastFrame > 300_000_000 {
                    // Frames stopped mid-seek: called off, the song stays where it was.
                    let start = self.scrub?.start ?? 0
                    self.scrub = nil
                    self.topSeek.reset()
                    Pointer.release()
                    DispatchQueue.main.async { MainActor.assumeIsolated { self.onSeek?(.cancelled(start)) } }
                }
                let stale = DispatchTime.now().uptimeNanoseconds &- self.lastFrame > 300_000_000
                guard stale, self.slide != nil || !self.recognizer.isIdle else { return false }
                if self.slide != nil { log.notice("watchdog ended a slide without frames") }
                return self.endSlide()
            }
            if hadSlide { self.publish(.hide(immediately: false)) }
        }
        timer.resume()
        watchdog = timer
    }
}

private let engineFrameCallback: MTFrameCallback = { device, touches, count, timestamp, _ in
    Engine.shared.receive(device: device, touches: touches, count: count, timestamp: timestamp)
    return 0
}
