import AppKit
import EdgewiseCore
import OSLog
import QuartzCore
import SwiftUI

/// The on-screen HUD: one clear, click-through overlay over the screen in use, drawing the timeline's frames: the
/// island above the Dock, and window placement's outline.
///
/// While something is up, the screen's display link drives every motion at the display's own rate (120 Hz on
/// ProMotion) and pauses as soon as nothing moves; a one-shot timer wakes the HUD for the next deadline (a part's time
/// is up, a playing song's clock moves on). With nothing up the overlay is ordered out and there is no display link,
/// no timer and nothing for SwiftUI to update.
///
/// `defaults write com.tavsan.edgewise hud.frameLog -bool true` logs one line per motion when it settles (subsystem
/// `com.tavsan.edgewise`, category `hud`): "morph: 39 frames, median 8.3 ms, worst 8.4 ms". Read at launch.
@MainActor final class HUDController: HUDPresenting {
    /// How long a card waits for its cover to be decoded before it comes up with the placeholder, seconds. Decoding
    /// takes a few milliseconds; this is only for a picture that will not open.
    static let coverWait = 0.25

    private var timeline = HUDTimeline()
    private let stage = HUDStage()
    private let artwork = HUDArtwork()
    private var panel: HUDPanel?
    private var host: NSHostingView<HUDStageView>?
    private var link: CADisplayLink?
    private var linkScreen: NSScreen?
    private var wake: Timer?
    /// While the island stands: looks again for a bar along the bottom, which shows and hides with the pointer.
    private var barWatch: Timer?
    private var screen: NSScreen?
    /// A card update waiting for its cover, and which one it is.
    private var waiting: (hud: MediaHUD, serial: Int)?
    private var serial = 0
    /// Kept for the app's life, like the controller.
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []

    private let frameLog: Bool
    /// Also receives each frame-log line (`--preview-hud` prints them).
    private let frameReport: (@MainActor (String) -> Void)?
    private var timings: [String: FrameTiming] = [:]
    private let logger = Logger(subsystem: "com.tavsan.edgewise", category: "hud")

    init(
        frameLog: Bool = UserDefaults.standard.bool(forKey: "hud.frameLog"),
        frameReport: (@MainActor (String) -> Void)? = nil
    ) {
        self.frameLog = frameLog
        self.frameReport = frameReport
        readAccessibility()
        let workspace = NSWorkspace.shared.notificationCenter
        let token = workspace.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.readAccessibility() }
        }
        observers.append((workspace, token))
        let screens = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
        observers.append((NotificationCenter.default, screens))
        BottomBar.prime()
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.warmUp() } }
    }

    /// Builds every content's view once, hidden, before anything shows. The first appearance of each content otherwise
    /// paid for building its view, two to four frames at 120 Hz (`--preview-hud`); later appearances reuse it. The
    /// overlay stays ordered out, so nothing is drawn on screen.
    private func warmUp() {
        guard panel == nil, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let now = CACurrentMediaTime()
        let date = Date()
        let fixtures = HUDFixtures.self
        let song = fixtures.song
        let cover = HUDPicture.key(for: song).flatMap { key in song.artwork.flatMap { HUDArtwork.decode($0, key: key) } }
        // Each content in its own timeline, caught mid-change so the views that only show while something changes (an
        // output swapping, a song sliding away, the skip count) are built too.
        let scripts: [[(at: Double, update: HUDUpdate)]] = [
            [(0, .level(fixtures.volume(0.5))), (0.05, .level(fixtures.volume(0.5, output: fixtures.airPods)))],
            [(0, .level(fixtures.brightness(1, nits: 1000, stretch: 0.3, boost: 0.4, ceiling: 1000, note: "Too warm")))],
            [
                (0, .media(MediaHUD(item: song, reason: .changed))),
                (0.05, .media(MediaHUD(item: song, reason: .skipped(total: 10), targetPosition: 80))),
                (0.1, .media(MediaHUD(item: fixtures.nextSong, reason: .next, side: 1))),
            ],
            [
                (0, .placement(
                    fixtures.placement(
                        fixtures.restoreStrip, selected: fixtures.stripStart, visible: screen.visibleFrame)))
            ],
            [(0, .scrub(ScrubHUD(items: fixtures.outputs, selected: 0, lead: 0, phase: .scrubbing)))],
            [(0, .toast(ActionToast(symbol: "checkmark", title: "Ready", failure: "Not now")))],
        ]
        var most = HUDFrame(calm: timeline.calm)
        for script in scripts {
            var one = HUDTimeline()
            for step in script {
                one.apply(step.update, at: now + step.at, date: date, cover: step.at == 0 ? cover : nil)
            }
            let moment = now + 0.15
            one.advance(to: moment)
            most = most.merging(one.frame(at: moment))
        }
        most.toasts[1] = most.toasts[0]
        most.volume?.presence = .shown
        most.brightness?.presence = .shown
        most.card?.presence = .shown
        most.placement?.presence = .shown
        most.scrub?.presence = .shown
        for slot in 0..<2 { most.toasts[slot]?.presence = .shown }

        self.screen = screen
        layOut()
        let panel = makePanel()
        panel.setFrame(screen.frame, display: false)
        stage.show(most)
        host?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        stage.show(HUDFrame(calm: timeline.calm))
        // Ordering the overlay in still costs a frame or two at the first entrance after it was ordered out (measured:
        // ordering it in once, transparent, at launch did not help). Keeping it ordered in while idle would avoid that
        // but keeps a window over everything, full-screen video included, so it is ordered out.
        self.screen = nil
    }

    // MARK: HUDPresenting

    func configure(_ appearance: AppearanceSettings) {
        timeline.configure(appearance, at: CACurrentMediaTime())
        stage.look.glass = appearance.glass
        refresh()
    }

    func apply(_ update: HUDUpdate) {
        guard case .media(let hud) = update, let item = hud.item, HUDPicture.key(for: item) != nil else {
            if case .media = update { waiting = nil }
            return show(update, cover: nil)
        }
        if let picture = artwork.picture(for: item) {
            waiting = nil
            return show(update, cover: picture)
        }
        // The cover is decoded off the main thread first, so the card comes up with it in the same frame.
        serial += 1
        let mine = serial
        waiting = (hud, mine)
        Task { [weak self] in
            guard let picture = await self?.artwork.decode(item), let self else { return }
            if let waiting = self.waiting, waiting.serial == mine {
                self.waiting = nil
                self.show(.media(waiting.hud), cover: picture)
            } else {
                // It took longer than the card would wait: it replaces the placeholder now.
                self.timeline.coverArrived(picture, at: CACurrentMediaTime())
                self.refresh()
            }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.coverWait))
            guard let self, let waiting = self.waiting, waiting.serial == mine else { return }
            self.waiting = nil
            self.show(.media(waiting.hud), cover: nil)
        }
    }

    // MARK: Showing

    private func show(_ update: HUDUpdate, cover: HUDPicture?) {
        let now = CACurrentMediaTime()
        timeline.advance(to: now)
        let comingUp = !timeline.isUp
        if comingUp { screen = screenFor(update) }
        // The island stands above the Dock, and above a bar of another app there: where it was last seen, then read
        // again at once; the answer comes within a frame or two, before the island has faded in.
        layOut()
        timeline.apply(update, at: now, date: Date(), cover: cover)
        if comingUp {
            upAt = now
            lookForBar()
        }
        refresh()
    }

    /// Moves everything on to now, draws it, and sets up whatever comes next: the display link while anything
    /// moves, a timer for the next deadline, or nothing at all.
    private func refresh() {
        let now = CACurrentMediaTime()
        timeline.advance(to: now)
        guard timeline.isUp else { return rest() }
        bringUp()
        watchBar()
        stage.show(timeline.frame(at: now))
        if timeline.moving(at: now).isEmpty {
            link?.isPaused = true
            flushTimings()
        } else {
            startLink()
        }
        scheduleWake()
    }

    @objc private func tick(_ link: CADisplayLink) {
        timeline.advance(to: link.timestamp)
        guard timeline.isUp else { return rest() }
        // Drawn for the moment the frame reaches the screen, not the moment it is made.
        let moment = max(link.targetTimestamp, timeline.time)
        stage.show(timeline.frame(at: moment))
        let moving = timeline.moving(at: moment)
        if frameLog { record(moving, at: link.timestamp) }
        if moving.isEmpty {
            link.isPaused = true
            flushTimings()
            scheduleWake()
        }
    }

    // MARK: Screen and panel

    /// The screen an update belongs on: window placement on the screen of the window it places, the rest on the
    /// screen in use.
    private func screenFor(_ update: HUDUpdate) -> NSScreen? {
        if case .placement(let hud) = update, let area = hud.screen ?? hud.targets.first {
            let centre = CGPoint(x: area.midX, y: area.midY)
            if let match = NSScreen.screens.first(where: { $0.frame.contains(centre) }) { return match }
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func layOut() {
        guard let screen else { return }
        let now = CACurrentMediaTime()
        let layout = HUDScreen.of(screen, bottomBar: BottomBar.known(on: screen))
        if stage.screen != layout {
            // An island already standing glides to its new line instead of jumping there; one that has only just come
            // up (still mostly see-through) is simply put there.
            if timeline.isUp, now - upAt > Self.settleTime, stage.screen.frame == layout.frame,
                layout.islandBottom != stage.screen.islandBottom
            {
                timeline.advance(to: now)
                timeline.shiftIsland(by: Double(stage.screen.islandBottom - layout.islandBottom), at: now)
                let before = Int(stage.screen.dock), after = Int(layout.dock)
                logger.info("bar \(before) → \(after) pt: the island moves")
            }
            stage.screen = layout
        }
        // Only when it differs: setting a full-screen panel's frame, even to the same one, costs a layout pass.
        if let panel, panel.frame != screen.frame { panel.setFrame(screen.frame, display: false) }
        if linkScreen != screen {
            link?.invalidate()
            link = nil
        }
    }

    /// Reads the bar along the bottom off the main thread; when it came, went or changed height, the island moves.
    private func lookForBar() {
        guard let screen else { return }
        BottomBar.read(screen) { [weak self] _ in
            guard let self, self.timeline.isUp, self.screen == screen else { return }
            let before = self.stage.screen
            self.layOut()
            if self.stage.screen != before { self.refresh() }
        }
    }

    /// Keeps looking for the bar while the island stands.
    private func watchBar() {
        guard barWatch == nil else { return }
        let timer = Timer(timeInterval: Self.barInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.lookForBar() }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        barWatch = timer
    }

    /// How often the bar is looked for while the island stands: a replacement dock slides in over about a quarter of a
    /// second.
    private static let barInterval = 0.2
    /// An island this new is put on its line rather than gliding there.
    private static let settleTime = 0.08
    /// When the island last came up.
    private var upAt = 0.0

    private func screensChanged() {
        guard timeline.isUp else { return }
        if let screen, !NSScreen.screens.contains(screen) { self.screen = NSScreen.main ?? NSScreen.screens.first }
        layOut()
    }

    private func bringUp() {
        if screen == nil {
            screen = NSScreen.main ?? NSScreen.screens.first
            layOut()
        }
        guard let screen else { return }
        let panel = self.panel ?? makePanel()
        if !panel.isVisible {
            layOut()
            panel.setFrame(screen.frame, display: false)
            panel.orderFrontRegardless()
        }
    }

    private func makePanel() -> HUDPanel {
        let panel = HUDPanel()
        let host = NSHostingView(rootView: HUDStageView(stage: stage))
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.contentView = host
        self.panel = panel
        self.host = host
        return panel
    }

    /// Nothing is up: the overlay goes, and with it the display link and the timer.
    private func rest() {
        link?.invalidate()
        link = nil
        linkScreen = nil
        wake?.invalidate()
        wake = nil
        barWatch?.invalidate()
        barWatch = nil
        flushTimings()
        stage.show(HUDFrame(calm: timeline.calm))
        panel?.orderOut(nil)
        screen = nil
    }

    // MARK: Clock

    private func startLink() {
        if let link {
            link.isPaused = false
            return
        }
        guard let screen else { return }
        // NSScreen's display link calls back on the main thread, at the rate of the screen it belongs to.
        let link = screen.displayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        linkScreen = screen
    }

    private func scheduleWake() {
        wake?.invalidate()
        wake = nil
        guard let deadline = timeline.nextDeadline else { return }
        let delay = max(deadline - CACurrentMediaTime(), 0.001)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = min(delay * 0.1, 0.02)
        RunLoop.main.add(timer, forMode: .common)
        wake = timer
    }

    // MARK: Accessibility

    private func readAccessibility() {
        let workspace = NSWorkspace.shared
        timeline.calm = workspace.accessibilityDisplayShouldReduceMotion
        var look = stage.look
        look.mode = workspace.accessibilityDisplayShouldReduceTransparency ? .solid : .live
        look.contrast = workspace.accessibilityDisplayShouldIncreaseContrast
        if look != stage.look { stage.look = look }
        if timeline.isUp { refresh() }
    }

    // MARK: Frame log

    private struct FrameTiming {
        var last: Double
        var intervals: [Double] = []
    }

    private func record(_ moving: [String], at timestamp: Double) {
        let names = Set(moving)
        for name in names {
            if var timing = timings[name] {
                timing.intervals.append(timestamp - timing.last)
                timing.last = timestamp
                timings[name] = timing
            } else {
                timings[name] = FrameTiming(last: timestamp)
            }
        }
        for name in timings.keys where !names.contains(name) { finish(name) }
    }

    private func flushTimings() {
        for name in timings.keys { finish(name) }
    }

    private func finish(_ name: String) {
        guard let timing = timings.removeValue(forKey: name), frameLog, !timing.intervals.isEmpty else { return }
        let sorted = timing.intervals.sorted()
        let median = sorted[sorted.count / 2] * 1000
        let worst = (sorted.last ?? 0) * 1000
        let line =
            "\(name): \(sorted.count + 1) frames, median \(median.formatted(.number.precision(.fractionLength(1)))) ms, worst \(worst.formatted(.number.precision(.fractionLength(1)))) ms"
        logger.log("\(line, privacy: .public)")
        frameReport?(line)
    }
}

/// The HUD's window: borderless, clear and click-through, above normal windows and the Dock, on every Space and
/// over full-screen apps. It never becomes key or main, so it never takes focus from the app in front.
final class HUDPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
        setAccessibilityElement(false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // Liquid Glass draws its active look (darker, clearer, its rim lit) only in a window AppKit thinks is active;
    // in any other window it turns paler and greyer. This window must never become key, so it says it is active.
    // Not public API: an AppKit window method of the same name, asked by the glass. Without it (if AppKit stops
    // asking) the glass falls back to its inactive look and nothing else changes. `docs/PRIVATE-APIS.md` lists it.
    @objc func _hasActiveAppearance() -> Bool { true }
    @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
}
