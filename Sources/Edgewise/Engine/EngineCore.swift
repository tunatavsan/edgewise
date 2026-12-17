import CoreGraphics
import Foundation
import EdgewiseCore
import Synchronization
import os

/// What the engine queue asks of the main actor. Each one is sent with `DispatchQueue.main.async`; the engine queue
/// never waits for an answer.
struct EngineHooks: Sendable {
    /// A tap, flick or corner gesture to carry out. `side`: -1 left, +1 right, nil for neither.
    var gesture: @MainActor @Sendable (Trigger, Double?) -> Void
    /// A top-edge scrub began: list its items and hand them back to `EngineCore.scrubItems` with this generation.
    var scrubBegan: @MainActor @Sendable (TopMode, Int) -> Void
    /// The finger lifted from a scrub that began.
    var scrubCommitted: @MainActor @Sendable (ScrubCommit) -> Void
    /// A line for the recent gestures list.
    var entry: @MainActor @Sendable (GestureLogEntry) -> Void
    /// A slide on `edge` ended (`action` is what it controlled) or was undone (`action` nil).
    var slideEnded: @MainActor @Sendable (Edge, EdgeAction?) -> Void
}

/// Where a scrub ended. `items` is nil when the list had not arrived yet; the main actor lists them then.
struct ScrubCommit: Sendable {
    var mode: TopMode
    var items: [ScrubHUD.Item]?
    /// The index in `items` the scrub began on.
    var start: Int
    /// The window placement plan, when it had arrived.
    var placement: PlacementPlan?
    /// Window placement: the choice the finger pointed at when it lifted (`PlacementPad.Choice`).
    var choice: PlacementPad.Choice = .middle
    var millimetres: Double
    var step: Double
}

/// The engine's own serial queue and everything that lives on it: the gesture pipeline, every `LevelControlling`
/// call, the pointer freeze, the top-edge scrub and the touch log.
///
/// Threading, the reason Edgewise 1 stalled: frames, settings, sleep and the keyboard's keys all come here, one at a
/// time. Nothing on this queue waits for the main thread; what the main actor must do is sent to it asynchronously.
/// The media-key tap thread may wait for this queue (`key`), never the main thread; the tap-click guard reads a
/// lock (`claim`). State below the `// engine queue` line is touched only on `queue`.
final class EngineCore: @unchecked Sendable {
    private static let log = Logger(subsystem: "com.tavsan.edgewise", category: "engine")
    /// A slide or scrub puts the pointer back where the finger landed if that was at most this long ago (Edgewise 1).
    static let slideAnchorSeconds = 3.0
    /// A flick puts it back if the finger landed at most the flick's duration plus this long ago.
    static let flickExtraSeconds = 0.3
    /// Never further than this: a pointer that has gone far was moved on purpose.
    static let anchorReach: CGFloat = 700

    let queue = DispatchQueue(label: "edgewise.engine", qos: .userInteractive)
    /// Read by the tap-click guard's thread.
    let claim = ClickClaim()
    /// Whether a media action will be sent: something is playing, or the reader is down and cannot tell. The main
    /// actor writes it as reports come in.
    let mediaWillSend = Mutex(true)

    private let levels: LevelControlling
    private let haptics: HapticOutput
    private let calibration: CalibrationRunning
    private let live: LiveTouches
    private let relay: HUDRelay
    private let verdictLog: VerdictLog

    // engine queue
    private var hooks: EngineHooks?
    private var settings = Settings()
    private var pipeline: GesturePipeline?
    /// Contacts in the newest frame.
    private var present: Set<Int> = []
    /// Contacts that were down when the pipeline was last reset: hidden from it until they lift, so a finger that
    /// was already moving is never taken for a new touch.
    private var stale: Set<Int> = []
    private var calibrating = false
    private var frozen = false
    /// The last lone finger to land, and when; `Pointer` remembers where the pointer was.
    private var landing: (id: Int, uptime: Double)?
    private var scrub: Scrub?
    private var scrubGeneration = 0
    /// Frame clock and uptime of the newest frame, both milliseconds, to put a key press on the frame clock.
    private var clock: (frame: Double, uptime: Double)?

    private struct Scrub {
        var generation: Int
        var mode: TopMode
        var step: Double
        var items: [ScrubHUD.Item]?
        var placement: PlacementPlan?
        /// The index the finger began on.
        var start = 0
        var millimetres = 0.0
        var index = 0
        var moved = false
        /// Window placement: travel from where the finger rested (millimetres, x right, y up) and what it points at.
        var aim = CGVector.zero
        var choice = PlacementPad.Choice.middle
    }

    init(
        levels: LevelControlling, haptics: HapticOutput, calibration: CalibrationRunning, live: LiveTouches,
        relay: HUDRelay, verdictLog: VerdictLog
    ) {
        self.levels = levels
        self.haptics = haptics
        self.calibration = calibration
        self.live = live
        self.relay = relay
        self.verdictLog = verdictLog
    }

    // MARK: Entry points (any thread; they return at once)

    func connect(_ hooks: EngineHooks) {
        queue.async { self.hooks = hooks }
    }

    func apply(_ settings: Settings) {
        queue.async { self.applyNow(settings) }
    }

    /// A frame from `TouchSource`, on its frame queue.
    func receive(_ frame: Frame, from trackpad: TrackpadInfo) {
        queue.async { self.process(frame, trackpad) }
    }

    /// The trackpad in use changed; nil: none is left.
    func trackpadChanged(_ trackpad: TrackpadInfo?) {
        guard trackpad == nil else { return }
        queue.async { self.drop() }
    }

    /// Input was stopped (turned off, restarted, quitting).
    func inputStopped() {
        queue.async { self.drop() }
    }

    /// The Mac is going to sleep: end whatever runs.
    func suspend() {
        queue.async { self.endEverything() }
    }

    func toggleMute() {
        queue.async { self.levels.toggleMute() }
    }

    /// The scrub's items, listed on the main actor; `start` is the index the finger begins on.
    func scrubItems(_ items: [ScrubHUD.Item], start: Int, generation: Int) {
        queue.async { self.receiveScrubItems(items, start: start, generation: generation) }
    }

    /// A window placement scrub's plan, worked out on the main actor.
    func scrubPlacement(_ plan: PlacementPlan, generation: Int) {
        queue.async { self.receiveScrubPlacement(plan, generation: generation) }
    }

    /// A volume, brightness or mute key, on the media-key tap's thread: waits for the engine queue (which never waits
    /// for the main thread) and says whether Edgewise served it.
    func key(_ press: MediaKeyPress) -> Bool {
        queue.sync { handleKey(press) }
    }

    /// Ends everything for good and drops the boost, so the gamma table goes back. Returns whether a boost was on.
    /// Waits for the engine queue: call it from a background queue, never the main thread.
    func shutDown() -> Bool {
        queue.sync {
            endEverything()
            hooks = nil
            levels.cancelAll()
            let boosted = levels.readout().boostOn
            var off = settings
            off.enabled = false
            settings = off
            levels.configure(off)
            return boosted
        }
    }

    // MARK: Frames

    private func process(_ frame: Frame, _ trackpad: TrackpadInfo) {
        let uptime = ProcessInfo.processInfo.systemUptime
        clock = (frame.time, uptime * 1000)
        let ids = Set(frame.contacts.map(\.id))
        let fingers = frame.contacts.filter { !$0.lifting }
        claim.setFingersDown(fingers.count)
        if fingers.count == 1, let finger = fingers.first, !present.contains(finger.id) {
            Pointer.rememberLanding()
            landing = (finger.id, uptime)
        }
        present = ids
        stale.formIntersection(ids)

        if let current = pipeline, current.surface != trackpad.surface {
            endEverything()
            pipeline = nil
        }
        if pipeline == nil {
            pipeline = GesturePipeline(configuration: GestureConfiguration(settings), surface: trackpad.surface)
        }

        if calibration.isRunning {
            if !calibrating {
                calibrating = true
                endEverything()
            }
            calibration.feed(frame)
            live.write(LiveTouches.Snapshot(contacts: frame.contacts, claimedID: nil, time: frame.time))
            return
        }
        if calibrating {
            calibrating = false
            stale = ids
        }
        guard settings.enabled, pipeline != nil else {
            live.write(LiveTouches.Snapshot(contacts: frame.contacts, claimedID: nil, time: frame.time))
            return
        }
        let fed =
            stale.isEmpty
            ? frame
            : Frame(
                time: frame.time, contacts: frame.contacts.filter { !stale.contains($0.id) },
                buttonDown: frame.buttonDown, sinceKeyPress: frame.sinceKeyPress)
        let events = pipeline!.feed(fed)
        let verdicts = pipeline!.drainVerdicts()
        route(events, verdicts: verdicts, time: frame.time)
        followPointer()
        record(verdicts)
        live.write(
            LiveTouches.Snapshot(contacts: frame.contacts, claimedID: pipeline?.claimedContactID, time: frame.time))
    }

    private func route(_ events: [GestureEvent], verdicts: [GestureVerdict], time: Double) {
        for event in events {
            switch event {
            case .edge(let edgeEvent):
                levels.handle(edgeEvent, activationLead: pipeline?.activationLead ?? 0, at: time)
                switch edgeEvent {
                case .ended(let edge):
                    let action = settings.edges.action(for: edge)
                    onMain { $0.slideEnded(edge, action) }
                case .cancelled(let edge, _):
                    onMain { $0.slideEnded(edge, nil) }
                default:
                    break
                }
            case .bottomTap(let zone):
                let trigger: Trigger =
                    switch zone {
                    case .left: .bottomLeftTap
                    case .middle: .bottomMiddleTap
                    case .right: .bottomRightTap
                    }
                act(trigger, side: zone == .left ? -1 : zone == .right ? 1 : nil, owesClick: true)
            case .bottomFlick(let direction):
                putBackAfterFlick(verdicts)
                act(
                    direction == .left ? .bottomFlickLeft : .bottomFlickRight, side: direction == .left ? -1 : 1,
                    owesClick: false)
            case .cornerDoubleTap(let corner):
                act(corner == .topLeft ? .topLeftDoubleTap : .topRightDoubleTap, side: nil, owesClick: true)
            case .scrub(let scrubEvent):
                handleScrub(scrubEvent)
            }
        }
    }

    /// A discrete gesture: the main actor carries out its action. A tap whose action will do something owes the
    /// click macOS makes of it.
    private func act(_ trigger: Trigger, side: Double?, owesClick: Bool) {
        let action = settings.bindings[trigger]
        guard action != .none else { return }
        let willAct = !action.isMedia || mediaWillSend.withLock { $0 }
        if owesClick, willAct { claim.owe() }
        onMain { $0.gesture(trigger, side) }
    }

    // MARK: Top-edge scrub

    private func handleScrub(_ event: ScrubEvent) {
        switch event {
        case .armed:
            // A resting finger only gets a tick: nothing opens until it slides.
            haptics.play(.tick)
        case .began:
            scrubGeneration += 1
            let started = Scrub(
                generation: scrubGeneration, mode: settings.top.mode, step: settings.top.stepMillimetres)
            scrub = started
            onMain { $0.scrubBegan(started.mode, started.generation) }
        case .moved(let millimetres):
            guard var current = scrub else { return }
            current.millimetres = millimetres
            current.moved = true
            if let position = position(of: current) {
                if position.index != current.index { haptics.play(.tick) }
                current.index = position.index
                scrub = current
                publish(current, lead: position.lead, phase: .scrubbing)
            } else {
                scrub = current
            }
        case .aimed(let x, let y):
            guard var current = scrub else { return }
            current.aim = CGVector(dx: x, dy: y)
            let choice = PlacementPad.choice(displacement: current.aim, previous: current.choice)
            if choice != current.choice { haptics.play(.tick) }
            current.choice = choice
            current.index = choice.rawValue
            current.moved = current.moved || choice != .middle
            scrub = current
            publish(current, lead: 0, phase: current.moved ? .scrubbing : .armed)
        case .ended:
            guard let current = scrub else { return }
            scrub = nil
            let commit = ScrubCommit(
                mode: current.mode, items: current.items, start: current.start, placement: current.placement,
                choice: current.choice, millimetres: current.millimetres, step: current.step)
            onMain { $0.scrubCommitted(commit) }
        case .cancelled:
            // Armed only: nothing was shown, nothing to take down.
            guard let current = scrub else { return }
            scrub = nil
            if let plan = current.placement {
                relay.send(.placement(placementHUD(current, plan: plan, lead: 0, phase: .cancelled)))
            } else if let items = current.items, !items.isEmpty {
                relay.send(.scrub(ScrubHUD(items: items, selected: current.index, lead: 0, phase: .cancelled)))
            }
        }
    }

    private func receiveScrubItems(_ items: [ScrubHUD.Item], start: Int, generation: Int) {
        guard var current = scrub, current.generation == generation else { return }
        current.items = items
        current.start = start
        let position = self.position(of: current) ?? (start, 0)
        current.index = position.index
        scrub = current
        publish(current, lead: position.lead, phase: current.moved ? .scrubbing : .armed)
    }

    private func receiveScrubPlacement(_ plan: PlacementPlan, generation: Int) {
        guard var current = scrub, current.generation == generation else { return }
        current.placement = plan
        current.start = plan.start
        let position = self.position(of: current) ?? (plan.start, 0)
        current.index = position.index
        scrub = current
        publish(current, lead: position.lead, phase: current.moved ? .scrubbing : .armed)
    }

    private func position(of scrub: Scrub) -> (index: Int, lead: Double)? {
        switch scrub.mode {
        case .appSwitcher, .outputDevice:
            guard let items = scrub.items else { return nil }
            return ScrubMath.position(
                millimetres: scrub.millimetres, step: scrub.step, count: items.count, start: scrub.start)
        case .windowPlacement:
            // Chosen by direction (`aimed`), not along a strip.
            guard scrub.placement != nil else { return nil }
            return (scrub.choice.rawValue, 0)
        case .tabs:
            return ScrubMath.position(millimetres: scrub.millimetres, step: scrub.step, count: nil)
        case .off:
            return nil
        }
    }

    private func publish(_ scrub: Scrub, lead: Double, phase: ScrubHUD.Phase) {
        if let plan = scrub.placement {
            relay.send(.placement(placementHUD(scrub, plan: plan, lead: lead, phase: phase)))
            return
        }
        // Tabs cannot be listed from outside their app: a tab scrub has steps and ticks but no strip.
        guard let items = scrub.items, !items.isEmpty else { return }
        relay.send(.scrub(ScrubHUD(items: items, selected: scrub.index, lead: lead, phase: phase)))
    }

    private func placementHUD(_ scrub: Scrub, plan: PlacementPlan, lead: Double, phase: ScrubHUD.Phase) -> PlacementHUD {
        PlacementHUD(
            layouts: plan.layouts, selected: scrub.choice.rawValue, lead: 0,
            pointer: PlacementPad.pointer(displacement: scrub.aim), phase: phase, targets: plan.targets,
            screen: plan.screen, appName: plan.appName, failure: plan.failure)
    }

    // MARK: Pointer

    /// Holds the pointer still while a slide or scrub owns a contact, and hands it back the moment none does.
    private func followPointer() {
        let claimed = pipeline?.claimedContactID
        if let claimed, !frozen {
            frozen = true
            Pointer.freeze(returningTo: landingPoint(for: claimed, within: Self.slideAnchorSeconds))
        } else if claimed == nil, frozen {
            releasePointer()
        }
    }

    private func releasePointer() {
        frozen = false
        Pointer.release()
    }

    /// Where the pointer was when `id` (any lone finger, with nil) landed, if that was recent and the pointer is
    /// still near it. Used once.
    private func landingPoint(for id: Int?, within seconds: Double) -> CGPoint? {
        guard let landing, id == nil || landing.id == id,
            ProcessInfo.processInfo.systemUptime - landing.uptime <= seconds, let point = Pointer.landing,
            let now = Pointer.location
        else { return nil }
        self.landing = nil
        let distance = hypot(now.x - point.x, now.y - point.y)
        guard distance <= Self.anchorReach else {
            Self.log.info("pointer left where it is: \(Int(distance), privacy: .public) pt away")
            return nil
        }
        return point
    }

    /// A flick moved the pointer as it went (it can only be told from a pointer move once it lifts): put it back.
    private func putBackAfterFlick(_ verdicts: [GestureVerdict]) {
        let milliseconds = verdicts.last { $0.kind == .bottomFlick && $0.accepted }?.numbers["milliseconds"] ?? 0
        guard let point = landingPoint(for: nil, within: milliseconds / 1000 + Self.flickExtraSeconds) else { return }
        Pointer.warp(to: point)
    }

    // MARK: Ending, resetting, settings

    /// Ends everything in flight: the pipeline's cancellations go to the levels and the HUD so nothing stays
    /// half-done, fingers already down are ignored until they lift, and the pointer is handed back.
    private func endEverything() {
        if pipeline != nil {
            let events = pipeline!.reset()
            let verdicts = pipeline!.drainVerdicts()
            route(events, verdicts: verdicts, time: frameClockNow())
            record(verdicts)
        }
        scrub = nil
        stale = present
        landing = nil
        releasePointer()
    }

    /// The trackpad went away or input stopped: nothing of it is kept.
    private func drop() {
        endEverything()
        pipeline = nil
        present = []
        stale = []
        claim.clear()
        live.write(LiveTouches.Snapshot())
    }

    private func applyNow(_ new: Settings) {
        settings = new
        if !new.enabled {
            endEverything()
        } else if let current = pipeline, current.configuration != GestureConfiguration(new) {
            let events = pipeline!.apply(GestureConfiguration(new))
            let verdicts = pipeline!.drainVerdicts()
            route(events, verdicts: verdicts, time: frameClockNow())
            record(verdicts)
            scrub = nil
            stale = present
            releasePointer()
        }
        levels.configure(new)
    }

    // MARK: Keys

    private func handleKey(_ press: MediaKeyPress) -> Bool {
        guard settings.enabled, settings.keys.handleMediaKeys else { return false }
        let time = frameClockNow()
        switch press.key {
        case .volumeUp: return levels.key(.volume, up: true, at: time)
        case .volumeDown: return levels.key(.volume, up: false, at: time)
        case .brightnessUp: return levels.key(.brightness, up: true, at: time)
        case .brightnessDown: return levels.key(.brightness, up: false, at: time)
        case .mute:
            // An output whose volume cannot be set is left to the system.
            guard levels.readout().volume != nil else { return false }
            levels.toggleMute()
            return true
        }
    }

    /// Now, on the frame clock (milliseconds).
    private func frameClockNow() -> Double {
        let now = ProcessInfo.processInfo.systemUptime * 1000
        guard let clock else { return now }
        return clock.frame + (now - clock.uptime)
    }

    // MARK: Log

    private func record(_ verdicts: [GestureVerdict]) {
        guard !verdicts.isEmpty else { return }
        verdictLog.append(verdicts)
        for verdict in verdicts {
            // Accepted gestures are reported by what they did (the action, the slide's level, the switch).
            guard let entry = GestureWords.rejection(verdict) else { continue }
            onMain { $0.entry(entry) }
        }
    }

    private func onMain(_ body: @escaping @MainActor @Sendable (EngineHooks) -> Void) {
        guard let hooks else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { body(hooks) } }
    }
}
