import Foundation
import EdgewiseCore
import Observation
import os

// The UI's contract. Windows and the menu bar panel read `AppState` and write `settings`; everything else they want
// done goes through `AppActions`. The engine fills both. Nothing in the UI talks to the engine or a platform module
// directly.

/// One recognised gesture or one rejection worth showing ("Tap bottom right · Skip forward", "Ignored: typing").
struct GestureLogEntry: Sendable, Equatable, Identifiable {
    let id: UUID
    var date: Date
    var title: String
    var detail: String?
    var symbol: String
    var accepted: Bool

    init(date: Date = Date(), title: String, detail: String? = nil, symbol: String, accepted: Bool) {
        id = UUID()
        self.date = date
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.accepted = accepted
    }
}

/// Whether Edgewise can do its work, and what is missing.
struct EngineHealth: Sendable, Equatable {
    /// The trackpad in use; nil when none was found.
    var trackpad: TrackpadInfo?
    /// MultitouchSupport could be loaded and its touch record checks out.
    var touchesAvailable = true
    /// Accessibility is granted (keyboard keys, taking back a tap's click, keyboard-shortcut actions).
    var accessibility = false
    /// The now-playing helper runs and reports.
    var mediaReader = false
    /// A problem to show in plain words, or nil.
    var problem: String?
}

/// Calibration as the UI sees it. Written on the main actor by the calibration controller.
enum CalibrationPhase: Sendable, Equatable {
    case idle
    /// A step is running.
    case running(CalibrationProgress)
    /// All steps are done and the recording is being analysed (up to a second or two).
    case analysing
    /// The numbers, and the proposal if it improves anything.
    case result(CalibrationResult)
    /// Calibration could not start or went wrong ("No trackpad found").
    case failed(String)
}

/// Where a running calibration is, refreshed at most about 30 times a second.
struct CalibrationProgress: Sendable, Equatable {
    var steps: [CalibrationStep]
    var index: Int
    /// The current attempt's target in a positive step; nil in a negative step.
    var target: CalibrationTarget?
    var targetIndex: Int
    var targetCount: Int
    /// The current step's attempts, oldest first (at most the last 12).
    var attempts: [CalibrationAttempt]
    /// Seconds a timed step has left; nil for a positive step.
    var secondsLeft: Double?
    /// The sentence the typing step shows.
    var sentence: String?

    var step: CalibrationStep { steps[min(index, steps.count - 1)] }
}

/// What the calibration page asks for.
enum CalibrationCommand: Sendable, Equatable {
    /// Starts from the first step (from `idle`, `result` or `failed`).
    case start
    case redoStep
    case skipStep
    /// Stops at once and throws everything away.
    case cancel
    /// Applies the proposal of a `result` and returns to `idle`.
    case apply
    /// Returns from `result` to `idle` without applying.
    case discard
}

/// Calibration's hold on the touch stream. The engine calls `feed` on the touch queue for every frame while
/// `isRunning` is true, and in that time sends no gesture to an action, the HUD or the levels (feedback during
/// calibration comes from calibration alone). `isRunning` is safe to read from any thread.
protocol CalibrationRunning: AnyObject, Sendable {
    var isRunning: Bool { get }
    func feed(_ frame: Frame)
    @MainActor func handle(_ command: CalibrationCommand)
}

/// The latest touches, written about 125 times a second from the touch queue and read by the trackpad drawing once
/// per display frame. Not observed: a reader pulls it from its display link.
final class LiveTouches: Sendable {
    struct Snapshot: Sendable, Equatable {
        var contacts: [Contact] = []
        /// The contact that drives a gesture right now, drawn highlighted.
        var claimedID: Int?
        /// Frame clock, milliseconds.
        var time: Double = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: Snapshot())

    func write(_ snapshot: Snapshot) { state.withLock { $0 = snapshot } }
    func read() -> Snapshot { state.withLock { $0 } }
}

/// Things the UI asks for. Implemented by the engine; every call comes on the main actor and returns at once.
@MainActor protocol AppActions: AnyObject {
    /// Applies `AppState.settings` after the UI changed it (already saved).
    func settingsChanged()
    func requestAccessibility()
    func openAccessibilitySettings()
    func setLaunchAtLogin(_ on: Bool)
    /// Plays a haptic so the user can feel the strength setting.
    func playHaptic(_ haptic: Haptic)
    /// Carries out an action as if a gesture had triggered it, with the same HUD and haptic feedback (the menu panel's
    /// media buttons, Try buttons in the window).
    func perform(_ action: Action)
    /// Calibration: start, redo or skip a step, cancel, apply or discard the result.
    func calibration(_ command: CalibrationCommand)
    /// Shows a sample HUD so the user can see an appearance setting.
    func previewHUD(_ update: HUDUpdate)
    /// Re-attaches the trackpad and the event taps, as at launch.
    func restart()
    func openMainWindow()
    func quit()
}

@MainActor @Observable final class AppState {
    /// The user's settings. Assigning saves them and tells the engine.
    var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            save()
            actions?.settingsChanged()
        }
    }

    var health = EngineHealth()
    var levels = LevelReadout()
    var nowPlaying: NowPlaying?
    /// Newest first, at most `recentLimit`.
    private(set) var recent: [GestureLogEntry] = []
    var launchAtLogin = false
    var calibration: CalibrationPhase = .idle

    @ObservationIgnored let live = LiveTouches()
    @ObservationIgnored weak var actions: AppActions?
    @ObservationIgnored private let defaults: UserDefaults

    static let recentLimit = 30

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var current = defaults.data(forKey: Settings.storageKey)
        var legacy = defaults.data(forKey: Settings.legacyStorageKey)
        if current == nil, legacy == nil, defaults === UserDefaults.standard,
            let previous = UserDefaults(suiteName: Self.previousDomain)
        {
            // Before 2.0 the app was called Kenar and kept its settings under that bundle identifier; a first launch
            // of Edgewise carries them over once (they are saved under the new identifier on the first change).
            current = previous.data(forKey: Settings.storageKey)
            legacy = previous.data(forKey: Settings.legacyStorageKey)
        }
        settings = Settings.load(current: current, legacy: legacy)
    }

    /// The defaults domain of Kenar, the app's name before 2.0.
    static let previousDomain = "com.tavsan.kenar"

    func log(_ entry: GestureLogEntry) {
        recent.insert(entry, at: 0)
        if recent.count > Self.recentLimit { recent.removeLast(recent.count - Self.recentLimit) }
    }

    private func save() {
        if let data = settings.encoded() { defaults.set(data, forKey: Settings.storageKey) }
    }
}
