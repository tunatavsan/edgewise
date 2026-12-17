import CoreAudio
import CoreGraphics
import Foundation
import EdgewiseCore
import os

/// Turns edge slides and the keyboard's volume and brightness keys into output changes, haptics and level displays.
/// A port of Edgewise 1's slide handling: the decisions that can be tested alone live in `EdgewiseCore/Level`; this class
/// keeps the state of a slide, the finger's side of the boost, and talks to the outputs.
///
/// Threading: calls come on the engine's serial queue, but state sits behind a lock anyway because the menu reads the
/// level and a timer ends a stale hold. Nothing here waits on CoreAudio, DisplayServices or the main thread: the
/// outputs hand out cached values, and writes and the boost's gamma work run on their own queues.
final class LevelController: LevelControlling, @unchecked Sendable {
    static let log = Logger(subsystem: "com.tavsan.edgewise", category: "levels")

    // MARK: Collaborators

    private let haptics: HapticOutput
    private let sink: @Sendable (HUDUpdate) -> Void
    let audio: AudioOutput
    let display: DisplayBrightness
    private let writer: OutputWriter
    private let smoother: OutputSmoother
    let boost: BoostOutput
    private let timers = DispatchQueue(label: "edgewise.levels.timers", qos: .userInteractive)

    // MARK: State (behind `lock`)

    private let lock = NSLock()
    private var settings = Settings()
    private var slide: Slide?
    /// The edge whose resting finger is showing the level before any slide.
    private var peeking: Edge?
    private var lastFlick: FlickMemory?
    /// The last brightness key press that met the top (frame clock, ms), for the double press through the wall.
    private var lastPressAtTop: Double?
    /// The finger's side of the boost; it outlives slides, since the boost stays on after the finger lifts.
    private var drive = BoostDrive()
    /// The panel refused the boost (another app boosts it); no more snaps until the displays change.
    private var boostRefused = false
    /// Heat or a low battery turned the boost away: no snapping until this uptime, so the wall does not keep
    /// snapping into nothing.
    private var boostPausedUntil = 0.0
    /// Why the boost was last turned away, shown at the wall while it stays turned away.
    private var boostNote: String?
    /// White at the top of the normal brightness range, in nits; places the detents.
    private var topNits = 600.0
    private var lastLearned = 0.0
    private var lastShown: (state: LevelHUD, uptime: Double)?
    /// Frame time against uptime at the latest event, to turn a timer's firing into frame time.
    private var clock: (frame: Double, uptime: Double)?
    private var overdueArmed = false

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
        /// Volume only: the elastic wall at the top of the range or at the headphone limit.
        var wall = VolumeWall()
        /// Seconds the first move took: the recognizer hands over the whole travel since touch-down at once.
        var leadSeconds = 1.0 / 125
        /// The boost when the slide began, so undoing the slide puts it back.
        var boostAtStart: Double?
        /// Brightness: the stroke started fast and may be a flick, which jumps straight to its stop, so its moves are
        /// not shown yet (nothing in between may show).
        var hold = FlickHold()
        var holding: Bool { hold.holding }
        /// Smoothed finger speed in pad heights per second, for telling a flick at the lift.
        var fingerSpeed = 0.0
        /// Brightness: the boost drive when the slide began, put back when a held stroke turns out to be a flick.
        var driveAtStart: BoostDrive?
    }

    /// A level Edgewise can change, and its state when a slide began.
    private struct Reading {
        var target: LevelTarget?
        /// What the slide starts from: 0 for muted audio.
        var level: Double
        /// The volume scalar under a mute, so undoing a slide restores it.
        var scalar: Double
        var muted: Bool
        /// Volume only: the output is a headset, so the headphone limit applies.
        var headphones = false
        /// Volume only: where the sound goes, named, always.
        var device: OutputLabel?

        static let unavailable = Reading(target: nil, level: 0, scalar: 0, muted: false)
    }

    private enum Effect {
        case write(LevelTarget, LevelCommand)
        case begin(LevelTarget, value: Double, floor: Double)
        case glide(LevelTarget, Double)
        case settle(LevelTarget)
        case stopGlide(LevelTarget)
        case prime(LevelTarget, muted: Bool)
        case haptic(Haptic)
        case show(LevelHUD)
        case hide(immediately: Bool)
        /// Bring the panel in line with the boost the finger's side holds.
        case boost
    }

    // MARK: Lifecycle

    init(haptics: HapticOutput, hud: @escaping @Sendable (HUDUpdate) -> Void) {
        self.haptics = haptics
        self.sink = hud
        let audio = AudioOutput()
        let display = DisplayBrightness()
        let writer = OutputWriter(audio: audio, display: display)
        self.audio = audio
        self.display = display
        self.writer = writer
        self.smoother = OutputSmoother(writer: writer)
        self.boost = BoostOutput(display: display)
        boost.wanted = { [weak self] in self?.currentBoost }
        boost.onEnded = { [weak self] ending in self?.boostEnded(ending) }
        boost.onBase = { [weak self] nits in self?.setTopNits(nits) }
        display.onScreensChanged = { [weak self] in self?.screensChanged() }
        display.onReading = { [weak self] level, white in self?.observeWhite(nits: white, level: level) }
        let first = display.snapshot()
        if let level = first.level, let white = first.whiteNits { observeWhite(nits: white, level: level) }
    }

    // MARK: LevelControlling

    var isSliding: Bool { lock.withLock { slide != nil } }

    func configure(_ settings: Settings) {
        haptics.configure(settings.feedback)
        boost.minimumBattery = settings.feel.boostMinimumBattery
        let (interrupted, dropBoost) = lock.withLock { () -> (Bool, Bool) in
            self.settings = settings
            // Turning the boost or the sliders off ends a boost that is on.
            var dropBoost = false
            if !settings.brightnessBoost || !settings.enabled, drive.boost != nil {
                drive.drop()
                dropBoost = true
            }
            guard !settings.enabled else { return (false, dropBoost) }
            return (endSlide(), dropBoost)
        }
        if dropBoost { boost.poke() }
        if interrupted { perform([.hide(immediately: true)]) }
    }

    func cancelAll() {
        let interrupted = lock.withLock { endSlide() }
        if interrupted { perform([.hide(immediately: true)]) }
    }

    func readout() -> LevelReadout {
        var readout = LevelReadout()
        if let output = audio.snapshot() {
            readout.output = output.name
            readout.muted = output.muted
            readout.volume = output.settable ? (output.muted ? 0 : output.volume) : nil
        }
        let panel = display.snapshot()
        if panel.display != nil, panel.settable {
            readout.brightness = panel.level
            readout.nits = panel.whiteNits.map { NitsReadout.rounded($0) }
        }
        readout.boostOn = lock.withLock { drive.boost != nil }
        return readout
    }

    func handle(_ event: EdgeEvent, activationLead: Double, at time: Double) {
        noteClock(time)
        switch event {
        case .began(let edge):
            let action = lock.withLock { settings.enabled ? settings.edges.action(for: edge) : .off }
            guard action != .off else { return }
            // The slide starts from what the cache holds; the refresh brings it up to date for the next one.
            refresh(action)
            display.sampleFast(for: 2)
            let reading = read(action)
            let effects = lock.withLock { begin(action: action, reading: reading, lead: activationLead) }
            perform(effects)
        case .touched(let edge):
            let action = lock.withLock {
                settings.enabled && settings.appearance.showOnTouch && slide == nil ? settings.edges.action(for: edge) : .off
            }
            guard action != .off else { return }
            refresh(action) { [weak self] in self?.updatePeek(edge) }
            perform(peek(edge, action: action, reading: read(action)))
        default:
            perform(lock.withLock { handle(event, at: time) })
        }
    }

    // MARK: Boost callbacks

    /// The boost the finger's side holds now; the boost output applies this rather than a value queued earlier, so a
    /// boost dropped in between never comes back.
    private var currentBoost: Double? { lock.withLock { drive.boost } }

    /// The boost went away on its own, or the panel would not take it: forget it here too.
    private func boostEnded(_ ending: BoostOutput.Ending) {
        lock.withLock {
            drive.drop()
            switch ending {
            case .dropped:
                boostNote = nil
            case .refused(let otherApp, let pause, let note):
                boostNote = note
                if otherApp { boostRefused = true }
                if pause > 0 { boostPausedUntil = ProcessInfo.processInfo.systemUptime + pause }
            }
        }
    }

    /// The screens changed: the boost may be possible again, or no longer.
    private func screensChanged() {
        let dropped = lock.withLock { () -> Bool in
            boostRefused = false
            guard !display.snapshot().boostPossible, drive.boost != nil else { return false }
            drive.drop()
            return true
        }
        if dropped { boost.poke() }
    }

    /// The luminance of white at brightness 1, measured.
    private func setTopNits(_ nits: Double) {
        guard nits.isFinite, (100...1200).contains(nits) else { return }
        lock.withLock {
            guard abs(nits - topNits) > 1 else { return }
            topNits = nits
            // The boost detents move with the top of the range.
            drive.detents = boostDetents()
        }
    }

    /// White measured at a settled `level` of the normal range: the top follows from the measured curve. Looked at
    /// most every 2 seconds.
    private func observeWhite(nits: Double, level: Double) {
        guard level >= 0.5, level <= 1 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let due = lock.withLock { () -> Bool in
            guard now - lastLearned >= 2 else { return false }
            lastLearned = now
            return true
        }
        if due { setTopNits(nits * exp(BrightnessScale.slope * (1 - level))) }
    }

    // MARK: Reading the outputs (cached)

    private func read(_ action: EdgeAction) -> Reading {
        switch action {
        case .volume:
            guard let output = audio.snapshot() else { return .unavailable }
            // An output with no software volume (some displays) still says where the sound goes.
            guard output.settable else {
                var reading = Reading.unavailable
                reading.device = OutputLabel(output)
                return reading
            }
            return Reading(
                target: .volume(output.device), level: output.muted ? 0 : output.volume, scalar: output.volume,
                muted: output.muted, headphones: output.headphones, device: OutputLabel(output))
        case .brightness:
            let panel = display.snapshot()
            guard let id = panel.display, panel.settable, let level = panel.level else { return .unavailable }
            return Reading(target: .brightness(id), level: level, scalar: level, muted: false)
        case .off:
            return .unavailable
        }
    }

    private func refresh(_ action: EdgeAction, then completion: (@Sendable () -> Void)? = nil) {
        switch action {
        case .volume: audio.refreshInBackground(then: completion)
        case .brightness: display.refreshInBackground(then: completion)
        case .off: break
        }
    }

    private func noteClock(_ frame: Double) {
        let uptime = ProcessInfo.processInfo.systemUptime * 1000
        lock.withLock { clock = (frame, uptime) }
    }

    // MARK: Peek

    private func peek(_ edge: Edge, action: EdgeAction, reading: Reading) -> [Effect] {
        lock.withLock { () -> [Effect] in
            // A slide that began meanwhile shows its own level.
            guard slide == nil else { return [] }
            peeking = edge
            var state = LevelHUD(
                action: action, level: reading.level, muted: reading.muted, available: reading.target != nil,
                phase: .peek)
            state.setOutput(reading.device)
            if action == .brightness, drive.boost != nil {
                state = brightnessState(level: reading.level, phase: .peek)
            }
            return [.show(state)]
        }
    }

    /// The refresh after a resting finger came back: show what it found, when it differs from what the peek showed.
    private func updatePeek(_ edge: Edge) {
        let effects = lock.withLock { () -> [Effect] in
            guard peeking == edge, slide == nil else { return [] }
            let action = settings.edges.action(for: edge)
            guard action != .off else { return [] }
            let reading = read(action)
            var state = LevelHUD(
                action: action, level: reading.level, muted: reading.muted, available: reading.target != nil,
                phase: .peek)
            state.setOutput(reading.device)
            if action == .brightness, drive.boost != nil {
                state = brightnessState(level: reading.level, phase: .peek)
            }
            return [.show(state)]
        }
        perform(effects)
    }

    // MARK: Beginning a slide (lock held)

    private func begin(action: EdgeAction, reading: Reading, lead: Double) -> [Effect] {
        guard settings.enabled, slide == nil else { return [] }
        // Volume moves in 5 % steps; brightness follows the finger continuously with detent ticks.
        let floor = min(settings.minimumBrightness, reading.level)
        let magnet = action == .brightness ? brightnessMagnet(floor: floor) : nil
        let mapper =
            action == .volume
            ? LevelMapper(
                start: reading.level, sensitivity: settings.edges.sensitivity, inverted: settings.edges.inverted,
                detentPercent: 0, floor: 0, step: 0.05, acceleration: .volume, ceiling: volumeCap(for: reading) ?? 1)
            : LevelMapper(
                start: reading.level, sensitivity: settings.edges.sensitivity, inverted: settings.edges.inverted,
                detentPercent: settings.feel.magnets ? 0 : settings.feedback.detentPercent,
                floor: settings.minimumBrightness, acceleration: .brightness, magnet: magnet)
        if action == .brightness {
            // Only a slide that starts at the wall (or in the boost) can go through it.
            drive.armed = reading.level >= 0.999 || drive.boost != nil
            drive.detents = boostDetents()
        }
        var started = Slide(action: action, mapper: mapper, reading: reading)
        started.touchedBoost = action == .brightness && drive.boost != nil
        started.boostAtStart = action == .brightness ? drive.boost : nil
        started.leadSeconds = min(max(lead / 1000, 1.0 / 125), 1)
        peeking = nil
        drive.relax()
        if action == .brightness { started.driveAtStart = drive }
        slide = started
        var effects: [Effect] = []
        if let target = reading.target {
            effects.append(.prime(target, muted: reading.muted))
            effects.append(.begin(target, value: reading.level, floor: mapper.floor))
            if settings.feedback.haptics, settings.feedback.tickOnStart { effects.append(.haptic(.tick)) }
        }
        var state = LevelHUD(action: action, level: reading.level, muted: reading.muted, available: reading.target != nil)
        state.setOutput(reading.device)
        if action == .brightness, drive.boost != nil { state = brightnessState(level: reading.level) }
        effects.append(.show(state))
        return effects
    }

    /// The headphone limit for a volume reading, as a level; nil when it does not apply.
    private func volumeCap(for reading: Reading) -> Double? {
        HeadphoneLimit.cap(headphones: reading.headphones, limitPercent: settings.feel.headphoneLimit)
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

    private var boostAllowed: Bool {
        display.snapshot().boostPossible && !boostRefused && settings.brightnessBoost
            && ProcessInfo.processInfo.systemUptime >= boostPausedUntil
    }

    // MARK: HUD states (lock held)

    private func volumeState(
        level: Double, muted: Bool, device: OutputLabel?, stretch: Double = 0, cap: Double? = nil, phase: LevelHUD.Phase = .adjusting
    ) -> LevelHUD {
        var state = LevelHUD(action: .volume, level: level, muted: muted, phase: phase)
        state.stretch = stretch
        state.cap = cap
        state.setOutput(device)
        return state
    }

    /// A brightness HUD state carrying the boost's stretch and position.
    private func brightnessState(level: Double, phase: LevelHUD.Phase = .adjusting) -> LevelHUD {
        var state = LevelHUD(action: .brightness, level: level, phase: phase)
        state.stretch = drive.stretch
        state.boost = drive.boost
        if drive.boost == nil, level >= 0.999, let note = boostNote, settings.brightnessBoost,
            display.snapshot().boostPossible,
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

    /// Brightness states get the panel's nits: the boost's aim while it is on, else the panel's reading now (at most
    /// a fifteenth of a second old while a slide runs). A detent's own number, set by the controller, is kept.
    private func withLiveNits(_ state: LevelHUD) -> LevelHUD {
        guard state.action == .brightness else { return state }
        var state = state
        if state.boost != nil {
            state.ceiling = boost.ceiling
            if let limit = state.ceiling, let shown = state.nits { state.nits = min(shown, limit) }
        }
        guard state.nits == nil else { return state }
        var nits = state.boost.flatMap { boost.nits(at: $0) } ?? display.snapshot().whiteNits
        if let limit = state.ceiling, let shown = nits { nits = min(shown, limit) }
        // Fifties (tens under 100): the reading never rests on 599 or 456.
        state.nits = nits.map { NitsReadout.rounded($0) }
        return state
    }

    // MARK: Moves (lock held)

    private func handle(_ event: EdgeEvent, at time: Double) -> [Effect] {
        switch event {
        case .began, .touched:
            return []

        case .released(let edge):
            // Only the peek's own HUD closes; a slide that began from another touch keeps it.
            guard peeking == edge, slide == nil else { return [] }
            peeking = nil
            return [.hide(immediately: false)]

        case .moved(_, let delta):
            let previousMove = slide?.lastMove
            let effects = moveSlide(delta, at: time)
            guard slide?.action == .brightness else { return effects }
            return holdingFlick(effects, delta: delta, previousMove: previousMove, at: time)

        case .ended:
            guard let current = slide else { return [] }
            slide = nil
            display.sampleFast(for: 2)
            var effects: [Effect] = [.hide(immediately: false)]
            if let target = current.reading.target { effects.insert(.settle(target), at: 0) }
            let previousFlick = lastFlick
            lastFlick = nil
            if current.action == .brightness { return endBrightness(current, after: previousFlick, at: time) }
            if current.action == .volume, current.wall.pull > 0 {
                let state = volumeState(level: current.mapper.level, muted: false, device: current.reading.device)
                effects.insert(.show(state), at: effects.count - 1)
            }
            return effects

        case .cancelled(_, let revert):
            guard let current = slide else { return [] }
            slide = nil
            lastFlick = nil
            if current.holding, let start = current.driveAtStart { drive = start }
            drive.relax()
            var effects: [Effect] = [.hide(immediately: true)]
            // Undoing the slide puts the boost back as it was: dropped if it snapped in, back on (and back in place)
            // if the slide moved it or took it away.
            if revert, current.action == .brightness, drive.boost != current.boostAtStart {
                if let start = current.boostAtStart {
                    drive.set(boost: start)
                } else {
                    drive.drop()
                }
                effects.insert(.boost, at: 0)
            }
            guard let target = current.reading.target else { return effects }
            // Restored whenever the slide is undone, even if the level came back to where it started: a muted
            // output was unmuted by the first step, and a mapper level of 0 stands for any scalar while muted.
            if revert {
                let command: LevelCommand =
                    current.action == .volume
                    ? .volume(level: current.reading.scalar, muted: current.reading.muted, muteFirst: current.reading.muted)
                    : .brightness(current.reading.scalar)
                effects.insert(contentsOf: [.stopGlide(target), .write(target, command)], at: 0)
            } else {
                effects.insert(.settle(target), at: 0)
            }
            return effects
        }
    }

    /// One move of the running slide, its effects not yet held back for a possible flick.
    private func moveSlide(_ delta: Double, at time: Double) -> [Effect] {
        var delta = delta
        guard var current = slide, let target = current.reading.target else { return [] }
        var effects: [Effect] = []
        let inverted = settings.edges.inverted
        let up = inverted ? -delta : delta
        if current.firstMove == nil { current.firstMove = time }
        current.travel += up
        let moveSeconds = current.lastMove.map { min(max((time - $0) / 1000, 0.002), 0.05) } ?? current.leadSeconds
        // Past 100 % volume the finger pulls against an elastic limit; it springs back and never goes further.
        if current.action == .volume,
            current.wall.claims(up: up, level: current.mapper.level, ceiling: current.mapper.ceiling)
        {
            switch current.wall.push(up: up, seconds: moveSeconds, ceiling: current.mapper.ceiling) {
            case .stretching(let stretch, let cap):
                current.lastMove = time
                slide = current
                return [
                    .show(
                        volumeState(
                            level: current.mapper.level, muted: false, device: current.reading.device, stretch: stretch,
                            cap: cap))
                ]
            case .released(let rest):
                delta = inverted ? -rest : rest
            }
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
                effects.append(.boost)
                if haptic { effects.append(.haptic(.limit)) }
            case .boosting:
                effects.append(.boost)
            case .caught:
                effects.append(.boost)
                if haptic { effects.append(.haptic(.mark)) }
            case .holding:
                break
            case .reachedPeak:
                effects.append(.boost)
                if haptic { effects.append(.haptic(.limit)) }
            case .released(let rest, let droppedBoost):
                if droppedBoost {
                    effects.append(.boost)
                    if haptic { effects.append(.haptic(.mark)) }
                }
                delta = inverted ? -rest : rest
            }
            effects.append(.show(brightnessState(level: current.mapper.level)))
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
        let shown =
            current.action == .brightness
            ? brightnessState(level: level)
            : volumeState(
                level: level, muted: level < 0.001, device: current.reading.device,
                cap: current.mapper.ceiling < 1 ? current.mapper.ceiling : nil)
        // The HUD shows where the finger is going; the output glides there.
        effects += [.glide(target, level), .show(shown)]
        if settings.feedback.haptics, let tick {
            switch tick {
            case .limit: effects.append(.haptic(.limit))
            case .mark: effects.append(.haptic(.mark))
            case .detent: effects.append(.haptic(.detent))
            }
        }
        return effects
    }

    // MARK: Flicks (lock held)

    /// After a brightness move. A stroke whose first moves are fast may be a flick, which jumps straight to the next
    /// stop: until it lifts as one, or outgrows one, its moves change nothing on screen.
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
        case .show:
            return effects
        case .hold:
            armOverdueRelease(age: age)
            return []
        case .release:
            return catchUp(current)  // too long or too slow for a flick: carry on as a slide
        }
    }

    /// A held stroke whose finger stopped sends no moves, so a timer shows it once it is past a flick's time.
    private func armOverdueRelease(age: Double) {
        guard !overdueArmed else { return }
        overdueArmed = true
        let delay = max(FlickHold.milliseconds - age, 0) / 1000 + 0.015
        timers.asyncAfter(deadline: .now() + delay) { [weak self] in self?.releaseOverdue() }
    }

    private func releaseOverdue() {
        let effects = lock.withLock { () -> [Effect] in
            overdueArmed = false
            guard var current = slide, current.holding, let clock else { return [] }
            let now = clock.frame + (ProcessInfo.processInfo.systemUptime * 1000 - clock.uptime)
            guard FlickHold.isOverdue(holding: true, firstMove: current.firstMove, time: now) else {
                armOverdueRelease(age: now - (current.firstMove ?? now))
                return []
            }
            current.hold.release()
            slide = current
            return catchUp(current)
        }
        perform(effects)
    }

    /// The state a held stroke reached, shown at once when it turns out not to be a flick.
    private func catchUp(_ current: Slide) -> [Effect] {
        guard let target = current.reading.target else { return [] }
        var effects: [Effect] = [.glide(target, current.mapper.level)]
        if drive.boost != current.boostAtStart {
            effects.append(.boost)
            if settings.feedback.haptics, current.boostAtStart == nil { effects.append(.haptic(.limit)) }
        }
        effects.append(.show(brightnessState(level: current.mapper.level)))
        return effects
    }

    /// The stop in nits a short, quick brightness stroke goes to, or nil when it was not a flick.
    private func flickStop(_ current: Slide, after previous: FlickMemory?, at time: Double) -> Double? {
        guard settings.feel.magnets else { return nil }
        let height = Surface.macBookPro14.heightMillimetres
        let startNits =
            current.boostAtStart.map { BoostScale.nits(at: $0, base: topNits) }
            ?? BrightnessScale.nits(at: current.mapper.startLevel, top: topNits)
        let stroke = FlickStroke(
            travel: current.travel, firstMove: current.firstMove, lastMove: current.lastMove,
            fingerSpeed: current.fingerSpeed, liftTime: time, startNits: startNits)
        let floor = BrightnessScale.nits(at: current.mapper.floor, top: topNits)
        let detail =
            "\(Int((abs(current.travel) * height).rounded())) mm in \(Int(time - (current.firstMove ?? time))) ms, \(Int(current.fingerSpeed * height)) mm/s at lift"
        switch FlickJudge.judge(
            stroke, previous: previous, floor: floor, top: topNits, peak: boostAllowed ? BoostScale.peak : nil)
        {
        case nil:
            return nil
        case .rejected(let reason, let nearMiss):
            if nearMiss { Self.log.info("brightness flick not taken (\(String(describing: reason), privacy: .public)): \(detail, privacy: .public)") }
            return nil
        case .noStopThatWay:
            Self.log.info("brightness flick not taken (no stop that way): \(detail, privacy: .public)")
            return nil
        case .stop(let stop, let memory):
            lastFlick = memory
            Self.log.info("brightness flick: \(Int(memory.from.rounded())) to \(Int(stop.rounded())) nits, \(detail, privacy: .public)")
            return stop
        }
    }

    /// When a brightness slide lifts. A flick goes straight to its stop; a stroke held as a possible flick shows where
    /// it got to; a finger still gliding towards a detent lands on it; the boost keeps its place and an unfinished
    /// pull springs back.
    private func endBrightness(_ current: Slide, after previous: FlickMemory?, at time: Double) -> [Effect] {
        let hide = Effect.hide(immediately: false)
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
                effects += [.glide(target, level), .settle(target), .boost]
                if haptics { effects.append(.haptic(entering ? .limit : .mark)) }
            } else {
                let leaving = drive.boost != nil
                if leaving { drive.drop() }
                level =
                    stop >= topNits * 0.999
                    ? 1 : min(max(BrightnessScale.level(forNits: stop, top: topNits), current.mapper.floor), 1)
                effects += [.glide(target, level), .settle(target)]
                if leaving { effects.append(.boost) }
                if haptics { effects.append(.haptic(.mark)) }
            }
            var state = brightnessState(level: level)
            state.nits = NitsReadout.rounded(stop)
            return effects + [.show(state), hide]
        }
        var effects: [Effect] = current.holding ? catchUp(current) : []
        // A finger still gliding towards a detent as it lifts lands on it.
        if drive.boost == nil, drive.pull == 0, let last = current.lastMove, time - last <= 30,
            let point = current.mapper.landing()
        {
            effects += [.glide(target, point), .show(brightnessState(level: point))]
            if haptics { effects.append(.haptic(.mark)) }
        }
        effects.append(.settle(target))
        if drive.pull > 0 || drive.boost != nil {
            // An unfinished pull springs back; a boost shows its final level once more before the HUD goes.
            drive.relax()
            effects.append(.show(brightnessState(level: current.mapper.level)))
        }
        effects.append(hide)
        return effects
    }

    /// Drops any slide. Returns whether a slide or a peek was showing the HUD.
    private func endSlide() -> Bool {
        let wasActive = slide != nil || peeking != nil
        lastFlick = nil
        // A held stroke showed nothing: the boost is where it was when the slide began.
        if let current = slide, current.holding, let start = current.driveAtStart { drive = start }
        if let target = slide?.reading.target { smoother.end(target) }
        slide = nil
        peeking = nil
        drive.relax()
        return wasActive
    }

    // MARK: Performing effects (lock not held)

    private func perform(_ effects: [Effect]) {
        for effect in effects {
            switch effect {
            case .write(let target, let command): writer.write(target, command)
            case .begin(let target, let value, let floor): smoother.begin(target, value: value, floor: floor)
            case .glide(let target, let level): smoother.retarget(target, level)
            case .settle(let target): smoother.end(target)
            case .stopGlide(let target): smoother.cancel(target)
            case .prime(let target, let muted): writer.prime(target, muted: muted)
            case .haptic(let haptic): haptics.play(haptic)
            case .boost: boost.poke()
            case .show(let state): show(state)
            case .hide(let immediately):
                lock.withLock { lastShown = nil }
                sink(.hide(immediately: immediately))
            }
        }
    }

    /// Sends a level to the HUD with live nits, unless it is the one just sent.
    private func show(_ state: LevelHUD) {
        let live = withLiveNits(state)
        let now = ProcessInfo.processInfo.systemUptime
        let repeated = lock.withLock { () -> Bool in
            if let last = lastShown, last.state == live, now - last.uptime < 0.25 { return true }
            lastShown = (live, now)
            return false
        }
        if !repeated { sink(.level(live)) }
    }
}

// MARK: - The keyboard's volume and brightness keys and the mute key

extension LevelController {
    func key(_ action: EdgeAction, up: Bool, at time: Double) -> Bool {
        let (handled, percent) = lock.withLock { (settings.keys.handleMediaKeys && settings.enabled, settings.keys.stepPercent) }
        guard handled else { return false }
        noteClock(time)
        let fine = CGEventSource.flagsState(.combinedSessionState).isSuperset(of: [.maskAlternate, .maskShift])
        let step = KeyStep.size(percent: percent, fine: fine)
        switch action {
        case .volume: return volumeKey(up: up, step: step)
        case .brightness: return brightnessKey(up: up, step: step, at: time)
        case .off: return false
        }
    }

    func toggleMute() {
        guard let output = audio.snapshot(), output.settable, output.canMute else { return }
        let muted = !output.muted
        let target = LevelTarget.volume(output.device)
        let cap = HeadphoneLimit.cap(headphones: output.headphones, limitPercent: lock.withLock { settings.feel.headphoneLimit })
        var state = LevelHUD(action: .volume, level: output.volume, muted: muted)
        state.cap = HeadphoneLimit.shown(level: output.volume, cap: cap)
        state.setOutput(OutputLabel(output))
        perform([
            .stopGlide(target), .prime(target, muted: output.muted),
            .write(target, .volume(level: nil, muted: muted, muteFirst: false)), .show(state), .hide(immediately: false),
        ])
    }

    /// Makes the output with this UID the default (off the caller's thread), then shows the volume with its name.
    func switchOutput(toUID uid: String) {
        audio.makeDefault(uid: uid) { [weak self] switched in
            if switched { self?.showVolume() } else { Self.log.error("could not switch the sound output") }
        }
    }

    /// The volume display for the current output, as after a key press that changed nothing.
    func showVolume() {
        guard let output = audio.snapshot() else { return }
        let cap = HeadphoneLimit.cap(headphones: output.headphones, limitPercent: lock.withLock { settings.feel.headphoneLimit })
        var state = LevelHUD(action: .volume, level: output.volume, muted: output.muted, available: output.settable)
        state.cap = HeadphoneLimit.shown(level: output.volume, cap: cap)
        state.setOutput(OutputLabel(output))
        perform([.show(state), .hide(immediately: false)])
    }

    private func volumeKey(up: Bool, step: Double) -> Bool {
        guard let output = audio.snapshot(), output.settable else { return false }
        let target = LevelTarget.volume(output.device)
        let cap = HeadphoneLimit.cap(headphones: output.headphones, limitPercent: lock.withLock { settings.feel.headphoneLimit })
        let next = KeyStep.volume(level: output.volume, muted: output.muted, up: up, step: step, cap: cap)
        var state = LevelHUD(action: .volume, level: next.level, muted: next.muted)
        state.cap = HeadphoneLimit.shown(level: next.level, cap: cap)
        state.setOutput(OutputLabel(output))
        // A glide still running from a slide would write over the key's level and mute state.
        perform([
            .stopGlide(target), .prime(target, muted: output.muted),
            .write(
                target, .volume(level: next.level != output.volume ? next.level : nil, muted: next.muted, muteFirst: false)),
            .show(state), .hide(immediately: false),
        ])
        return true
    }

    private func brightnessKey(up: Bool, step: Double, at time: Double) -> Bool {
        let panel = display.snapshot()
        guard let id = panel.display, panel.settable, let reading = panel.level, pointerIsOn(id) else { return false }
        let target = LevelTarget.brightness(id)
        // A slide on the left edge owns brightness until it ends; the key does nothing meanwhile.
        guard !smoother.isSliding(target) else { return true }
        display.sampleFast(for: 2)
        let effects = lock.withLock { brightnessKeyEffects(target: target, reading: reading, up: up, step: step, at: time) }
        perform(effects)
        return true
    }

    /// Lock held: what a brightness key does.
    private func brightnessKeyEffects(
        target: LevelTarget, reading: Double, up: Bool, step: Double, at time: Double
    ) -> [Effect] {
        // While boosted the keys move the boost; below its bottom it drops back to the normal range.
        if let boosted = drive.boost, settings.brightnessBoost, settings.enabled {
            let next = boosted + (up ? 1 : -1) * step * 2
            if next < 0 { drive.drop() } else { drive.set(boost: next) }
            return [.boost, .show(brightnessState(level: 1)), .hide(immediately: false)]
        }
        // A held key steps from where the last press is heading, not from a level still gliding there.
        let level = smoother.target(for: target) ?? reading
        // The wall: a second brightness up within 0.4 s of meeting the top snaps the boost in.
        if up, level >= 0.999 {
            if KeyStep.isDoublePress(last: lastPressAtTop, now: time), boostAllowed, settings.enabled,
                drive.boost == nil, slide == nil
            {
                lastPressAtTop = nil
                drive.set(boost: BoostDrive.snapLanding)
                return [.boost, .show(brightnessState(level: 1)), .hide(immediately: false)]
            }
            lastPressAtTop = time
            var wall = LevelHUD(action: .brightness, level: 1)
            wall.stretch = BoostDrive.unarmedStretch / 2  // the wall gives a little: press again to go through
            return [.show(wall), .hide(immediately: false)]
        }
        lastPressAtTop = nil
        let floor = min(settings.minimumBrightness, level)
        let next = KeyStep.brightness(level: level, up: up, step: step, minimum: settings.minimumBrightness)
        // The same glide a slide gets, so held keys ramp smoothly.
        return [
            .begin(target, value: reading, floor: min(floor, reading)), .glide(target, next), .settle(target),
            .show(LevelHUD(action: .brightness, level: next)), .hide(immediately: false),
        ]
    }

    /// Whether the pointer is on the built-in display: a key changes the screen the user is looking at.
    private func pointerIsOn(_ display: CGDirectDisplayID) -> Bool {
        guard let location = CGEvent(source: nil)?.location else { return true }
        var displays = [CGDirectDisplayID](repeating: 0, count: 8)
        var count: UInt32 = 0
        guard CGGetDisplaysWithPoint(location, 8, &displays, &count) == .success, count > 0 else { return true }
        return displays.prefix(Int(count)).contains(display)
    }
}
