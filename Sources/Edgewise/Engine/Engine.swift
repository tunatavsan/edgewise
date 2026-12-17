import AppKit
import EdgewiseCore
import SwiftUI
import os

/// The app: owns every module and routes between them. Touches go to the engine queue (`EngineCore`); actions, the
/// HUD's main-actor side, the UI's requests and `AppState` upkeep happen here, on the main actor.
///
/// The main thread never waits: not for the engine queue, the touch queue, audio, the display or a helper. Reads that
/// take a lock someone else may hold, or IPC (levels, health, the login item), run on `upkeep` and come back with
/// `DispatchQueue.main.async`; starting and stopping input and taps runs on `lifecycle`.
@MainActor final class Engine: AppActions {
    nonisolated private static let log = Logger(subsystem: "com.tavsan.edgewise", category: "engine")
    /// Skip taps this close together add up on the card (+10, +20 …).
    static let skipRunSeconds = 1.5
    /// A new song this soon after Edgewise asked for the next or previous one is that one, not a change by itself.
    static let trackChangeSeconds = 4.0
    /// How long after a card went up a cover that arrives late is still handed to it.
    static let lateArtworkSeconds = 3.0

    let state: AppState
    private(set) var interface: EdgewiseInterface?
    private let hud: HUDController
    private let haptics: TrackpadHaptics
    private let relay: HUDRelay
    private let levels: LevelController
    private let media: MediaController
    private let system: SystemActions
    private let calibrator: CalibrationController
    private let core: EngineCore
    private let tapGuard: TapClickGuard
    private let keyTap: MediaKeyTap
    private let input: TrackpadInput

    /// Starts and stops input and the taps, in the order asked. It may wait on their queues, never on main.
    private let lifecycle = DispatchQueue(label: "edgewise.lifecycle", qos: .userInitiated)
    /// Reads that cost a lock or IPC, off the main thread.
    private let upkeep = DispatchQueue(label: "edgewise.upkeep", qos: .utility)

    private struct Running: Equatable {
        var input = false
        var clickGuard = false
        var keys = false
    }

    private var applied: EdgewiseCore.Settings
    private var running = Running()
    private var timers: [DispatchSourceTimer] = []
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []
    private var trackpadKnown = false
    private var inputProblem: String?
    private var mediaHealthy = false
    private var sawFirstReport = false
    private var skipRun: (total: Double, at: Date)?
    /// The last song card sent, so a cover that arrives in a later report of the same song can follow it.
    private var lastCard: (hud: MediaHUD, at: Date)?
    private var trackChange: (reason: MediaHUD.Reason, side: Double?, at: Date)?
    private var throttle = RecentThrottle()
    private var stopping = false

    init() {
        let state = AppState()
        let hud = HUDController()
        let haptics = TrackpadHaptics()
        let relay = HUDRelay { [weak hud] update in hud?.apply(update) }
        let levels = LevelController(haptics: haptics, hud: { relay.send($0) })
        let media = MediaController()
        let system = SystemActions(levels: levels)
        let calibration = CalibrationController(state: state, haptics: haptics, window: { Engine.mainWindow() })
        let core = EngineCore(
            levels: levels, haptics: haptics, calibration: calibration, live: state.live, relay: relay,
            verdictLog: VerdictLog())
        let claim = core.claim
        self.state = state
        self.hud = hud
        self.haptics = haptics
        self.relay = relay
        self.levels = levels
        self.media = media
        self.system = system
        calibrator = calibration
        self.core = core
        tapGuard = TapClickGuard { tapToClick in claim.take(tapToClick: tapToClick) }
        keyTap = MediaKeyTap { press in core.key(press) }
        input = TrackpadInput()
        applied = state.settings
    }

    /// The main window while it is open (calibration runs in it).
    static func mainWindow() -> NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.contentViewController is NSHostingController<MainView> }
    }

    // MARK: Lifecycle

    func launch() {
        state.actions = self
        let interface = EdgewiseInterface(state: state)
        self.interface = interface
        // Read before anything else runs: the launch event is current only now.
        let atLogin = EdgewiseInterface.launchedAsLoginItem
        core.connect(hooks())
        let settings = state.settings
        hud.configure(settings.appearance)
        haptics.configure(settings.feedback)
        core.apply(settings)
        system.glidesWindows = settings.top.animateWindows
        media.start { [weak self] item in self?.nowPlayingChanged(item) }
        input.observeProblems { [weak self] _ in self?.refreshHealth() }
        observe()
        startTimers()
        updateRunning()
        refreshHealth()
        refreshLevels()
        refreshLaunchAtLogin()
        // Edgewise has no menu bar item: opened by hand it shows its window; started at login it stays in the background.
        if !atLogin { openMainWindow() }
    }

    /// Hands the pointer back, stops input and the taps, drops the boost so the gamma table goes back, then calls
    /// `done` (possibly twice: once when finished, once at the deadline).
    func shutDown(then done: @escaping @MainActor @Sendable () -> Void) {
        guard !stopping else { return }
        stopping = true
        Pointer.releaseNow()
        for timer in timers { timer.cancel() }
        timers = []
        for observer in observers { observer.center.removeObserver(observer.token) }
        observers = []
        let (input, core, tapGuard, keyTap, media) = (input, core, tapGuard, keyTap, media)
        lifecycle.async {
            input.stop()
            core.inputStopped()
            tapGuard.stop()
            keyTap.stop()
            // The boost queue puts the table back on its own queue: give it a moment before the process ends.
            if core.shutDown() { Thread.sleep(forTimeInterval: 0.35) }
            media.stop()
            DispatchQueue.main.async { MainActor.assumeIsolated { done() } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { MainActor.assumeIsolated { done() } }
    }

    private func hooks() -> EngineHooks {
        EngineHooks(
            gesture: { [weak self] trigger, side in self?.gesture(trigger, side: side) },
            scrubBegan: { [weak self] mode, generation in self?.scrubBegan(mode, generation: generation) },
            scrubCommitted: { [weak self] commit in self?.scrubCommitted(commit) },
            entry: { [weak self] entry in self?.log(entry) },
            slideEnded: { [weak self] edge, action in self?.slideEnded(edge, action: action) })
    }

    private func observe() {
        let workspace = NSWorkspace.shared.notificationCenter
        let sleep = workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) {
            [core] _ in core.suspend()
        }
        // The system says when any app's Accessibility changes; the permission is readable a moment later.
        let distributed = DistributedNotificationCenter.default()
        let trust = distributed.addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshHealth()
                self?.refreshHealth(after: 0.5)
            }
        }
        observers = [(workspace, sleep), (distributed, trust)]
    }

    private func startTimers() {
        let (input, media, levels) = (input, media, levels)
        let health = DispatchSource.makeTimerSource(queue: upkeep)
        health.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(200))
        // `@Sendable` keeps both handlers off the main actor: they run on `upkeep`, and a handler left main-actor
        // isolated traps there on its first tick (Swift 6 checks the isolation of closures handed to Dispatch).
        health.setEventHandler { @Sendable [weak self] in
            let sample = Engine.sampleHealth(input: input, media: media)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.applyHealth(sample) } }
        }
        let readout = DispatchSource.makeTimerSource(queue: upkeep)
        readout.schedule(deadline: .now() + 0.5, repeating: 0.5, leeway: .milliseconds(50))
        readout.setEventHandler { @Sendable [weak self] in
            let value = levels.readout()
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.setLevels(value) } }
        }
        health.resume()
        readout.resume()
        timers = [health, readout]
    }

    /// What should run: input while Edgewise is on (or calibrating), the click guard while taps or corners can act, the
    /// key tap while Edgewise handles the keys. Changes are carried out on `lifecycle`, in order.
    private func updateRunning() {
        guard !stopping else { return }
        let settings = state.settings
        let wanted = Running(
            input: settings.enabled || calibrator.isRunning || calibrationActive,
            clickGuard: settings.enabled && (settings.bottom.taps || settings.corners.enabled),
            keys: settings.enabled && settings.keys.handleMediaKeys)
        guard wanted != running else { return }
        let before = running
        running = wanted
        let (input, core, tapGuard, keyTap) = (input, core, tapGuard, keyTap)
        let handlers = inputHandlers()
        lifecycle.async {
            if wanted.input != before.input {
                if wanted.input {
                    input.start(onFrame: handlers.frame, onChange: handlers.change)
                } else {
                    input.stop()
                    core.inputStopped()
                }
            }
            if wanted.clickGuard != before.clickGuard {
                if wanted.clickGuard { tapGuard.start() } else { tapGuard.stop() }
            }
            if wanted.keys != before.keys {
                if wanted.keys { keyTap.start() } else { keyTap.stop() }
            }
        }
    }

    private var calibrationActive: Bool {
        switch state.calibration {
        case .running, .analysing: true
        default: false
        }
    }

    private func inputHandlers() -> (
        frame: @Sendable (Frame, TrackpadInfo) -> Void, change: @MainActor @Sendable (TrackpadInfo?) -> Void
    ) {
        let core = core
        return (
            { frame, trackpad in core.receive(frame, from: trackpad) },
            { [weak self] trackpad in self?.trackpadChanged(trackpad) }
        )
    }

    private func trackpadChanged(_ trackpad: TrackpadInfo?) {
        trackpadKnown = true
        haptics.attach(multitouchID: trackpad?.multitouchID ?? 0)
        core.trackpadChanged(trackpad)
        var health = state.health
        health.trackpad = trackpad
        health.problem = problem(for: health)
        if health != state.health { state.health = health }
    }

    // MARK: AppActions

    func settingsChanged() {
        let new = state.settings
        let old = applied
        applied = new
        core.apply(new)
        system.glidesWindows = new.top.animateWindows
        if new.feedback != old.feedback { haptics.configure(new.feedback) }
        if new.appearance != old.appearance { hud.configure(new.appearance) }
        updateRunning()
    }

    func requestAccessibility() {
        upkeep.async { _ = Permissions.promptForAccessibility() }
        refreshHealth(after: 1)
    }

    func openAccessibilitySettings() {
        Permissions.openAccessibilitySettings()
    }

    func setLaunchAtLogin(_ on: Bool) {
        upkeep.async { [weak self] in
            let failure = LoginItem.setEnabled(on)
            let enabled = LoginItem.isEnabled
            if let failure { Engine.log.error("open at login: \(failure, privacy: .public)") }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.state.launchAtLogin != enabled else { return }
                    self.state.launchAtLogin = enabled
                }
            }
        }
    }

    func playHaptic(_ haptic: Haptic) {
        haptics.play(haptic)
    }

    func perform(_ action: Action) {
        run(action, trigger: nil, side: nil)
    }

    func calibration(_ command: CalibrationCommand) {
        calibrator.handle(command)
        updateRunning()
    }

    func previewHUD(_ update: HUDUpdate) {
        relay.send(update)
    }

    func restart() {
        guard !stopping else { return }
        let wanted = running
        let (input, core, tapGuard, keyTap) = (input, core, tapGuard, keyTap)
        let handlers = inputHandlers()
        lifecycle.async {
            input.stop()
            core.inputStopped()
            tapGuard.stop()
            keyTap.stop()
            if wanted.input { input.start(onFrame: handlers.frame, onChange: handlers.change) }
            if wanted.clickGuard { tapGuard.start() }
            if wanted.keys { keyTap.start() }
        }
        refreshHealth(after: 1.5)
    }

    func openMainWindow() {
        interface?.showMainWindow()
    }

    func quit() {
        NSApp.terminate(nil)
    }

    // MARK: Actions

    private func gesture(_ trigger: Trigger, side: Double?) {
        run(state.settings.bindings[trigger], trigger: trigger, side: side)
    }

    /// One path for every action, whether a gesture, the menu panel or a Try button asked for it.
    private func run(_ action: Action, trigger: Trigger?, side: Double?) {
        // Nothing plays while the user calibrates.
        guard !stopping, !calibrator.isRunning else { return }
        switch action {
        case .none:
            return
        case .playPause, .nextTrack, .previousTrack, .skipForward, .skipBackward:
            runMedia(action, trigger: trigger, side: side ?? Self.side(of: action))
        case .muteToggle:
            // The level display shows the new state.
            core.toggleMute()
            haptics.play(.confirm)
            logAction(action, trigger: trigger, failure: nil)
        default:
            let failure = system.perform(action)
            if let failure { Self.log.info("\(action.logTitle, privacy: .public) failed: \(failure, privacy: .public)") }
            let corner: Corner? =
                switch trigger {
                case .topLeftDoubleTap: .topLeft
                case .topRightDoubleTap: .topRight
                default: nil
                }
            relay.send(
                .toast(ActionToast(symbol: action.symbol, title: action.title, failure: failure, corner: corner)))
            haptics.play(failure == nil ? .confirm : .limit)
            logAction(action, trigger: trigger, failure: failure)
        }
    }

    private static func side(of action: Action) -> Double? {
        switch action {
        case .skipBackward, .previousTrack: -1
        case .skipForward, .nextTrack: 1
        default: nil
        }
    }

    private func runMedia(_ action: Action, trigger: Trigger?, side: Double?) {
        let item = state.nowPlaying
        // The reader says nothing plays: sending would at best do nothing, at worst open the Music app.
        if mediaHealthy, item == nil {
            mediaFailed("Nothing is playing", item: nil, action: action, trigger: trigger, side: side)
            return
        }
        let seconds = state.settings.media.skipSeconds
        let command: MediaCommand
        var skipped: Double?
        switch action {
        case .playPause:
            command = .togglePlayPause
        case .nextTrack:
            command = .next
            trackChange = (.next, side, Date())
        case .previousTrack:
            command = .previous
            trackChange = (.previous, side, Date())
        case .skipForward:
            command = .skip(seconds: seconds)
            skipped = seconds
        case .skipBackward:
            command = .skip(seconds: -seconds)
            skipped = -seconds
        default:
            return
        }
        let total = skipped.map(addSkip)
        let wasPlaying = item?.isPlaying ?? false
        media.send(command) { [weak self] result in
            self?.mediaResult(
                result, action: action, trigger: trigger, side: side, wasPlaying: wasPlaying, skipped: skipped,
                total: total)
        }
    }

    /// Skips in a row add up while the card is up.
    private func addSkip(_ seconds: Double) -> Double {
        let now = Date()
        var total = seconds
        if let run = skipRun, now.timeIntervalSince(run.at) <= Self.skipRunSeconds { total += run.total }
        skipRun = (total, now)
        return total
    }

    private func mediaResult(
        _ result: MediaResult, action: Action, trigger: Trigger?, side: Double?, wasPlaying: Bool, skipped: Double?,
        total: Double?
    ) {
        // A late answer (the player took its time) must not show anything or buzz while calibration runs.
        guard !calibrator.isRunning else { return }
        switch result {
        case .done(let position):
            guard var item = state.nowPlaying else {
                // Sent, but the reader cannot say what plays: a plain confirmation instead of a card.
                relay.send(.toast(ActionToast(symbol: action.symbol, title: action.title)))
                haptics.play(.confirm)
                logAction(action, trigger: trigger, failure: nil)
                return
            }
            let reason: MediaHUD.Reason
            switch action {
            case .playPause:
                reason = wasPlaying ? .paused : .resumed
                // The report of the new state may still be on its way; the card shows it now.
                let now = Date()
                item.elapsed = item.position(at: now)
                item.timestamp = now
                item.rate = wasPlaying ? 0 : 1
            case .nextTrack: reason = .next
            case .previousTrack: reason = .previous
            default: reason = .skipped(total: total ?? skipped ?? 0)
            }
            relay.send(
                .media(
                    MediaHUD(item: item, reason: reason, side: side, targetPosition: skipped == nil ? nil : position)))
            haptics.play(.confirm)
            logAction(action, trigger: trigger, failure: nil)
        case .unavailable(let why):
            if let skipped, var run = skipRun {
                run.total -= skipped
                skipRun = run
            }
            if action == .nextTrack || action == .previousTrack { trackChange = nil }
            mediaFailed(why, item: state.nowPlaying, action: action, trigger: trigger, side: side)
        }
    }

    private func mediaFailed(_ why: String, item: NowPlaying?, action: Action, trigger: Trigger?, side: Double?) {
        relay.send(.media(MediaHUD(item: item, reason: .failed(why), side: side)))
        haptics.play(.limit)
        logAction(action, trigger: trigger, failure: why)
    }

    private func nowPlayingChanged(_ item: NowPlaying?) {
        let old = state.nowPlaying
        if old != item { state.nowPlaying = item }
        updateMediaGate()
        let first = !sawFirstReport
        sawFirstReport = true
        guard let item, !stopping, !calibrator.isRunning else { return }
        if let old, old.isSameItem(as: item) {
            // A new song's cover usually comes a moment after its title, in a later report: hand it to the card that
            // is still up, which fades it in where the placeholder was.
            if old.artworkID != item.artworkID, item.artwork != nil, let card = lastCard,
                card.hud.item?.isSameItem(as: item) == true,
                Date().timeIntervalSince(card.at) <= Self.lateArtworkSeconds
            {
                var hud = card.hud
                hud.item = item
                lastCard = (hud, card.at)
                relay.send(.media(hud))
            }
            return
        }
        // What was already playing when Edgewise started is no news.
        if first, old == nil { return }
        var reason = MediaHUD.Reason.changed
        var side: Double?
        if let change = trackChange, Date().timeIntervalSince(change.at) <= Self.trackChangeSeconds {
            reason = change.reason
            side = change.side
        }
        trackChange = nil
        skipRun = nil
        let hud = MediaHUD(item: item, reason: reason, side: side)
        lastCard = (hud, Date())
        relay.send(.media(hud))
    }

    private func updateMediaGate() {
        let will = !mediaHealthy || state.nowPlaying != nil
        core.mediaWillSend.withLock { $0 = will }
    }

    // MARK: Top-edge scrub

    private func scrubBegan(_ mode: TopMode, generation: Int) {
        if mode == .windowPlacement {
            core.scrubPlacement(system.placementPlan(), generation: generation)
            return
        }
        let items = system.scrubItems(for: mode)
        core.scrubItems(items, start: system.scrubStart(for: mode, items: items), generation: generation)
    }

    private func scrubCommitted(_ commit: ScrubCommit) {
        // A commit that lands after calibration started (the finger lifted just before) must not act.
        guard !stopping, !calibrator.isRunning else { return }
        if commit.mode == .windowPlacement {
            placementCommitted(commit)
            return
        }
        let items = commit.items ?? system.scrubItems(for: commit.mode)
        let start = commit.items == nil ? system.scrubStart(for: commit.mode, items: items) : commit.start
        let listed = commit.mode == .appSwitcher || commit.mode == .outputDevice
        let position = ScrubMath.position(
            millimetres: commit.millimetres, step: commit.step, count: listed ? items.count : nil, start: start)
        let item = listed && !items.isEmpty ? items[position.index] : nil
        let failure = system.commitScrub(commit.mode, item: item, steps: position.index)
        if !items.isEmpty {
            relay.send(.scrub(ScrubHUD(items: items, selected: position.index, lead: 0, phase: .committed)))
        }
        let moved = position.index != start
        if let failure {
            relay.send(.toast(ActionToast(symbol: commit.mode.symbol, title: commit.mode.title, failure: failure)))
            haptics.play(.limit)
        } else if moved {
            haptics.play(.confirm)
        }
        guard moved || failure != nil else { return }
        let done: String
        if let item {
            done = commit.mode == .outputDevice ? "Sound now plays on \(item.title)" : "Switched to \(item.title)"
        } else {
            let steps = abs(position.index)
            done = "\(steps) \(steps == 1 ? "tab" : "tabs") \(position.index > 0 ? "forward" : "back")"
        }
        log(
            GestureLogEntry(
                title: "Top edge", detail: failure ?? done, symbol: commit.mode.symbol, accepted: failure == nil))
    }

    /// The finger lifted from a window placement: start the window's move, show the choice as committed while it
    /// glides, then say how it went. A move that fails once under way is reported when it has.
    private func placementCommitted(_ commit: ScrubCommit) {
        let plan = commit.placement ?? system.pendingPlacement ?? .unavailable("No window to place")
        let index = commit.choice.rawValue
        let name = plan.appName ?? "Window"
        let layout = plan.layouts.indices.contains(index) ? plan.layouts[index] : .fill
        let done = layout == .restore ? "\(name) put back" : "\(name) to \(layout.title.lowercased())"
        let report: @MainActor @Sendable (String?) -> Void = { [weak self] failure in
            guard let self else { return }
            self.log(
                GestureLogEntry(
                    title: "Top edge", detail: failure ?? done, symbol: TopMode.windowPlacement.symbol,
                    accepted: failure == nil))
            Self.log.info("placement: \(failure ?? "done", privacy: .public)")
        }
        let failure =
            plan.failure
            ?? system.commitPlacement(index, animate: state.settings.top.animateWindows) { [weak self] failure in
                guard let self else { return }
                if let failure {
                    // It failed under way: the HUD showed it committed; say so now.
                    self.relay.send(
                        .toast(
                            ActionToast(
                                symbol: TopMode.windowPlacement.symbol, title: TopMode.windowPlacement.title,
                                failure: failure)))
                    self.haptics.play(.limit)
                }
                report(failure)
            }
        relay.send(
            .placement(
                PlacementHUD(
                    layouts: plan.layouts, selected: index, lead: 0, phase: failure == nil ? .committed : .cancelled,
                    targets: plan.targets, screen: plan.screen, appName: plan.appName, failure: failure)))
        haptics.play(failure == nil ? .confirm : .limit)
        if let failure { report(failure) }
    }

    // MARK: Recent gestures and upkeep

    private func log(_ entry: GestureLogEntry) {
        guard throttle.allow(at: entry.date) else { return }
        state.log(entry)
    }

    private func logAction(_ action: Action, trigger: Trigger?, failure: String?) {
        // Only gestures go in the list; the menu's buttons and Try are not gestures.
        guard let trigger else { return }
        log(
            GestureLogEntry(
                title: trigger.title, detail: failure.map { "\(action.title) · \($0)" } ?? action.title,
                symbol: action.symbol, accepted: failure == nil))
    }

    /// Right after a slide: the readout (the output may still be gliding a moment), and the slide's line.
    private func slideEnded(_ edge: EdgewiseCore.Edge, action: EdgeAction?) {
        let levels = levels
        upkeep.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            let readout = levels.readout()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.setLevels(readout)
                    if let action, let entry = GestureWords.slide(edge: edge.rawValue, action: action, readout: readout) {
                        self.log(entry)
                    }
                }
            }
        }
    }

    private func setLevels(_ readout: LevelReadout) {
        if state.levels != readout { state.levels = readout }
    }

    private func refreshLevels() {
        let levels = levels
        upkeep.async { [weak self] in
            let value = levels.readout()
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.setLevels(value) } }
        }
    }

    private func refreshLaunchAtLogin() {
        upkeep.async { [weak self] in
            let enabled = LoginItem.isEnabled
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.state.launchAtLogin != enabled else { return }
                    self.state.launchAtLogin = enabled
                }
            }
        }
    }

    private struct HealthSample: Sendable {
        var inputProblem: String?
        var inputAvailable: Bool
        var accessibility: Bool
        var mediaReader: Bool
    }

    /// Reads that may wait (a lock, tccd, the media queue): upkeep queue only.
    nonisolated private static func sampleHealth(input: TrackpadInput, media: MediaController) -> HealthSample {
        HealthSample(
            inputProblem: input.problem, inputAvailable: Multitouch.shared.inputAvailable,
            accessibility: Permissions.isAccessibilityGranted, mediaReader: media.isHealthy)
    }

    private func refreshHealth(after delay: Double = 0) {
        let (input, media) = (input, media)
        upkeep.asyncAfter(deadline: .now() + delay) { [weak self] in
            let sample = Engine.sampleHealth(input: input, media: media)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.applyHealth(sample) } }
        }
    }

    private func applyHealth(_ sample: HealthSample) {
        guard !stopping else { return }
        inputProblem = sample.inputProblem
        var health = state.health
        health.touchesAvailable = sample.inputProblem == nil && sample.inputAvailable
        health.accessibility = sample.accessibility
        health.mediaReader = sample.mediaReader
        health.problem = problem(for: health)
        if health != state.health { state.health = health }
        if sample.mediaReader != mediaHealthy {
            mediaHealthy = sample.mediaReader
            updateMediaGate()
        }
        // A calibration that ended while Edgewise is off lets input stop again.
        updateRunning()
    }

    /// The first thing in the way, in plain words.
    private func problem(for health: EngineHealth) -> String? {
        if !health.touchesAvailable { return inputProblem ?? "The trackpad can’t be read on this macOS" }
        if trackpadKnown, health.trackpad == nil { return "No trackpad found" }
        if !health.accessibility { return "Accessibility is off" }
        return nil
    }
}
