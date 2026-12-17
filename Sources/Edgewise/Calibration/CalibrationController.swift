import AppKit
import EdgewiseCore
import Observation
import Synchronization
import os

private let calibrationLog = Logger(subsystem: "com.tavsan.edgewise", category: "calibration")

/// Runs calibration: owns the `CalibrationSession`, publishes `AppState.calibration`, plays the per-attempt haptics,
/// keeps the window on top behind a `CalibrationShield`, saves the recording and applies the result.
///
/// Contract (fixed): the initializer and the `CalibrationRunning` conformance. The body is the calibration feature's.
///
/// Threads: `feed` runs on the engine's touch queue about 125 times a second, the idle clock on a queue of its own,
/// everything else on the main actor. The session lives behind one lock that each of them holds only for the work on
/// the session itself; haptics play and progress is published after the lock is let go, and nothing here ever waits
/// for the main thread.
final class CalibrationController: CalibrationRunning, @unchecked Sendable {
    /// The typing step's sentence: plain words, no names, easy to type without looking twice.
    static let sentence = "A calm river carries small boats past the old mill every morning."
    /// Progress reaches the page at most this often; attempts in between are coalesced, the latest wins.
    static let publishInterval = 1.0 / 30
    /// The page shows the newest attempts only.
    static let attemptsShown = 12

    /// Everything the touch queue, the idle clock and the main actor share.
    private struct Shared {
        var session: CalibrationSession?
        /// Bumped by every start and cancel, so work that finishes late for an older run is dropped.
        var run = 0
        var running = false
        /// The last real frame: its clock (milliseconds) and when it arrived (uptime seconds).
        var lastFrameTime: Double?
        var lastFrameUptime: TimeInterval = 0
        /// The clock of the last frame fed, real or from the idle clock, so time never runs backwards.
        var lastFedTime = -Double.infinity
        var publishScheduled = false
        var lastPublishUptime: TimeInterval = 0
    }

    private let shared = Mutex(Shared())
    /// Recordings being written; `waitForSaves` is for a tool that exits right after the result.
    private let saves = DispatchGroup()
    private let haptics: HapticOutput
    private let stage: Stage
    private let clockQueue = DispatchQueue(label: "edgewise.calibration.clock", qos: .userInitiated)

    /// `window` returns the main window while it is open (the calibration page lives there), else nil.
    @MainActor init(state: AppState, haptics: HapticOutput, window: @escaping @MainActor () -> NSWindow?) {
        self.haptics = haptics
        stage = Stage(state: state, window: window)
    }

    // MARK: Main-actor knobs

    /// Where recordings are saved: `~/Library/Application Support/Edgewise/Calibration` unless a check points it
    /// elsewhere.
    @MainActor var recordingsFolder: URL {
        get { stage.recordingsFolder }
        set { stage.recordingsFolder = newValue }
    }

    /// Feeds an empty frame now and then while no touch arrives, so a timed step counts down and a finished step moves
    /// on while the hands are off the trackpad. Replays turn it off: their frames carry their own time.
    @MainActor var idleClock: Bool {
        get { stage.idleClockEnabled }
        set { stage.idleClockEnabled = newValue }
    }

    /// Called with every phase the controller publishes (for headless checks).
    @MainActor var onPhase: ((CalibrationPhase) -> Void)? {
        get { stage.onPhase }
        set { stage.onPhase = newValue }
    }

    // MARK: CalibrationRunning

    var isRunning: Bool { shared.withLock { $0.running } }

    /// Blocks until the recordings being written are on disk, or `seconds` pass.
    func waitForSaves(seconds: Double) {
        _ = saves.wait(timeout: .now() + seconds)
    }

    func feed(_ frame: Frame) {
        advance(with: frame)
    }

    @MainActor func handle(_ command: CalibrationCommand) {
        switch command {
        case .start: start()
        case .redoStep: change { $0.redoStep() }
        case .skipStep: change { $0.skipStep() }
        case .cancel: cancel(to: .idle)
        case .apply: apply()
        case .discard:
            if case .result = stage.state.calibration { stage.publish(.idle) }
        }
    }

    // MARK: Starting and stopping

    @MainActor private func start() {
        switch stage.state.calibration {
        case .running, .analysing: return
        case .idle, .result, .failed: break
        }
        guard let trackpad = stage.state.health.trackpad else {
            stage.publish(.failed("No trackpad found"))
            return
        }
        let settings = stage.state.settings
        let session = CalibrationSession(
            settings: settings, surface: trackpad.surface, steps: CalibrationStep.plan(for: settings))
        let (run, progress) = shared.withLock { shared -> (Int, CalibrationProgress?) in
            shared.run += 1
            shared.session = session
            shared.running = !session.isFinished
            shared.lastFrameTime = nil
            shared.lastFedTime = -.infinity
            shared.publishScheduled = false
            return (shared.run, shared.running ? Self.progress(of: session) : nil)
        }
        stage.begin(settings: settings, surface: trackpad.surface)
        guard let progress else {
            // Nothing to ask for: straight to the analysis, which says so in numbers.
            finish(run: run)
            return
        }
        stage.publish(.running(progress))
        stage.raise { [weak self] in self?.cancel(to: .idle) }
        stage.watchTrackpad { [weak self] in self?.cancel(to: .failed("The trackpad was disconnected")) }
        if stage.idleClockEnabled { startClock() }
    }

    /// Stops whatever runs, at once, and throws it away.
    @MainActor private func cancel(to phase: CalibrationPhase) {
        shared.withLock { shared in
            shared.run += 1
            shared.running = false
            shared.session = nil
            shared.publishScheduled = false
        }
        stage.end()
        stage.publish(phase)
    }

    @MainActor private func apply() {
        guard case .result(let result) = stage.state.calibration else { return }
        // A proposal that does not improve on the current settings is never applied.
        if result.improves {
            // Onto the settings as they are now: the result may have sat on screen while the top mode or the power
            // switch changed, and only the values calibration measured are its to set.
            stage.state.settings = result.applying(to: stage.state.settings, at: Date())
        }
        stage.publish(.idle)
    }

    /// Redo or skip: changes the session on the main actor and publishes at once.
    @MainActor private func change(_ body: @Sendable (inout CalibrationSession) -> Void) {
        let outcome = shared.withLock { shared -> (run: Int, finished: Bool, progress: CalibrationProgress?)? in
            guard shared.running, shared.session != nil else { return nil }
            body(&shared.session!)
            let session = shared.session!
            if session.isFinished { shared.running = false }
            return (shared.run, session.isFinished, session.isFinished ? nil : Self.progress(of: session))
        }
        guard let outcome else { return }
        if outcome.finished {
            finish(run: outcome.run)
        } else if let progress = outcome.progress {
            stage.publish(.running(progress))
        }
    }

    // MARK: Feeding

    private struct Fed: Sendable {
        var attempts: [CalibrationAttempt]
        var run: Int
        var finished: Bool
        /// Seconds until the next publish may go out, when this frame schedules one.
        var publishAfter: Double?
    }

    /// Feeds a real frame, or with `nil` an empty one from the idle clock when no frame came for a while.
    private func advance(with frame: Frame?) {
        let now = ProcessInfo.processInfo.systemUptime
        // Asked outside the lock: the same sources the trackpad input reads for real frames.
        let idle = frame == nil ? Self.idleInputs() : nil
        let fed = shared.withLock { shared -> Fed? in
            guard shared.running, shared.session != nil else { return nil }
            let next: Frame
            if let frame {
                next = frame
                shared.lastFrameTime = frame.time
                shared.lastFrameUptime = now
            } else {
                guard let idle, let last = shared.lastFrameTime else { return nil }
                let quiet = now - shared.lastFrameUptime
                guard quiet >= Self.idleAfter else { return nil }
                // A little behind the wall clock, so a real frame delivered late is still newer.
                let time = max(shared.lastFedTime, last + (quiet - Self.idleMargin) * 1000)
                next = Frame(time: time, contacts: [], buttonDown: idle.buttonDown, sinceKeyPress: idle.sinceKeyPress)
            }
            shared.lastFedTime = max(shared.lastFedTime, next.time)
            let attempts = shared.session!.feed(next)
            let finished = shared.session!.isFinished
            if finished { shared.running = false }
            var publishAfter: Double?
            if !finished, !shared.publishScheduled {
                shared.publishScheduled = true
                publishAfter = max(0, shared.lastPublishUptime + Self.publishInterval - now)
            }
            return Fed(attempts: attempts, run: shared.run, finished: finished, publishAfter: publishAfter)
        }
        guard let fed else { return }
        for attempt in fed.attempts { haptics.play(Self.haptic(for: attempt)) }
        let run = fed.run
        if fed.finished {
            DispatchQueue.main.async { MainActor.assumeIsolated { self.finish(run: run) } }
        } else if let delay = fed.publishAfter {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                MainActor.assumeIsolated { self.publishProgress(run: run) }
            }
        }
    }

    @MainActor private func publishProgress(run: Int) {
        let now = ProcessInfo.processInfo.systemUptime
        let progress = shared.withLock { shared -> CalibrationProgress? in
            // A publish scheduled for an earlier run leaves the current run's schedule alone.
            guard shared.run == run else { return nil }
            shared.publishScheduled = false
            shared.lastPublishUptime = now
            guard shared.running, let session = shared.session else { return nil }
            return Self.progress(of: session)
        }
        guard let progress else { return }
        stage.publish(.running(progress))
    }

    static func haptic(for attempt: CalibrationAttempt) -> Haptic {
        switch attempt.outcome {
        case .hit: .confirm
        case .missed, .falseTrigger: .limit
        }
    }

    static func progress(of session: CalibrationSession) -> CalibrationProgress {
        let steps = session.steps
        let index = min(session.stepIndex, max(steps.count - 1, 0))
        return CalibrationProgress(
            steps: steps, index: index, target: session.target, targetIndex: session.targetIndex,
            targetCount: session.targetCount, attempts: Array(session.attempts.suffix(attemptsShown)),
            secondsLeft: session.secondsLeft, sentence: session.step == .typing ? sentence : nil)
    }

    // MARK: Idle clock

    /// The idle clock ticks this often and feeds a frame once no real frame came for `idleAfter`.
    static let idleTick = 0.05
    static let idleAfter = 0.1
    /// How far behind the wall clock an idle frame is stamped.
    static let idleMargin = 0.03

    private struct IdleInputs {
        var buttonDown: Bool
        var sinceKeyPress: Double
    }

    private static func idleInputs() -> IdleInputs {
        IdleInputs(
            buttonDown: CGEventSource.buttonState(.hidSystemState, button: .left),
            sinceKeyPress: CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) * 1000)
    }

    @MainActor private func startClock() {
        let timer = makeClock()
        stage.clock = timer
        timer.resume()
    }

    /// Built outside the main actor: a handler made there would be the main actor's, and the timer fires on
    /// `clockQueue`.
    private nonisolated func makeClock() -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: clockQueue)
        timer.schedule(deadline: .now() + Self.idleTick, repeating: Self.idleTick, leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in self?.advance(with: nil) }
        return timer
    }

    // MARK: Finishing

    /// The session is done: lower the shield, save the recording, analyse it off the main thread, show the result.
    @MainActor private func finish(run: Int) {
        let recording = shared.withLock { shared -> Recording? in
            guard shared.run == run, let session = shared.session else { return nil }
            shared.running = false
            shared.session = nil
            return session.recording()
        }
        guard let recording else { return }
        stage.end()
        stage.publish(.analysing)
        let settings = stage.startSettings ?? stage.state.settings
        let folder = stage.recordingsFolder
        if !recording.frames.isEmpty {
            let saves = saves
            saves.enter()
            DispatchQueue.global(qos: .utility).async { @Sendable in
                Self.save(recording, in: folder)
                saves.leave()
            }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = CalibrationAnalysis.analyze(recording, current: settings)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // Cancelled or restarted meanwhile: this result belongs to nobody.
                    guard self.shared.withLock({ $0.run }) == run, case .analysing = self.stage.state.calibration
                    else { return }
                    self.stage.publish(.result(result))
                }
            }
        }
    }

    private static func save(_ recording: Recording, in folder: URL) {
        let name = Date().formatted(.iso8601.timeSeparator(.omitted)) + ".jsonl"
        let url = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try recording.write(to: url.path)
            calibrationLog.info("Saved the calibration recording (\(recording.frames.count) frames)")
        } catch {
            calibrationLog.error("Could not save the calibration recording: \(error.localizedDescription)")
        }
    }

    static var defaultRecordingsFolder: URL {
        let support =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("Edgewise/Calibration", isDirectory: true)
    }
}

// MARK: - Main-actor side

/// What only the main actor touches: the app state, the window and its shield, the idle clock's timer.
@MainActor private final class Stage {
    let state: AppState
    let window: @MainActor () -> NSWindow?
    var recordingsFolder = CalibrationController.defaultRecordingsFolder
    var idleClockEnabled = true
    var onPhase: ((CalibrationPhase) -> Void)?
    /// The settings and pad the running calibration started with.
    private(set) var startSettings: Settings?
    private(set) var startSurface: Surface?
    var clock: DispatchSourceTimer?
    private var shield: CalibrationShield?
    private var closeObserver: (any NSObjectProtocol)?
    /// Bumped by `end`, so a trackpad watch armed for an older run stops re-arming.
    private var watchGeneration = 0

    init(state: AppState, window: @escaping @MainActor () -> NSWindow?) {
        self.state = state
        self.window = window
    }

    func publish(_ phase: CalibrationPhase) {
        state.calibration = phase
        onPhase?(phase)
    }

    func begin(settings: Settings, surface: Surface) {
        startSettings = settings
        startSurface = surface
    }

    /// Floats the window and holds back clicks outside it; `onClose` runs if the window closes while it is up.
    func raise(onClose: @escaping @MainActor @Sendable () -> Void) {
        guard shield == nil, let window = window() else { return }
        let shield = CalibrationShield()
        shield.raise(around: window)
        self.shield = shield
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { _ in
            MainActor.assumeIsolated { onClose() }
        }
    }

    /// Fails the run if the trackpad goes away or another one takes its place.
    func watchTrackpad(onLoss: @escaping @MainActor @Sendable () -> Void) {
        let generation = watchGeneration
        withObservationTracking {
            _ = state.health.trackpad
        } onChange: { [weak self] in
            // Called before the change lands; look once it has.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.watchGeneration == generation else { return }
                    if self.state.health.trackpad?.surface != self.startSurface {
                        onLoss()
                    } else {
                        self.watchTrackpad(onLoss: onLoss)
                    }
                }
            }
        }
    }

    /// Undoes everything a run set up: the idle clock, the shield and the floating window, the watches. Safe to call
    /// more than once.
    func end() {
        clock?.cancel()
        clock = nil
        shield?.lower()
        shield = nil
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
        watchGeneration += 1
    }
}
