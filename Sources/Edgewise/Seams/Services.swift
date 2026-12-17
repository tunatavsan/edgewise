import Foundation
import EdgewiseCore

// Interfaces between the app's modules. Each module implements its protocol; the engine composes them. Threading is
// part of the contract and written on each requirement.

// MARK: - Trackpad input (Platform)

/// A trackpad Edgewise reads.
struct TrackpadInfo: Sendable, Equatable {
    var name: String
    var surface: Surface
    /// The registry's Multitouch ID, for the haptic actuator; 0 when unknown.
    var multitouchID: UInt64
    var isBuiltIn: Bool
}

/// Reads raw touches. Keeps itself attached without help: a trackpad that appears later (a Magic Trackpad connecting,
/// a virtual device list changing) is picked up, and after wake the callbacks are registered again. It never blocks
/// its callback thread on the main thread, audio or the display.
protocol TouchSource: AnyObject, Sendable {
    /// Starts delivering frames. `onFrame` runs on one private high-priority serial queue, about 125 times a second
    /// while fingers are down. `onChange` runs on the main actor whenever the trackpad in use changes (nil: none).
    /// Calling it again replaces the handlers.
    func start(
        onFrame: @escaping @Sendable (Frame, TrackpadInfo) -> Void,
        onChange: @escaping @MainActor @Sendable (TrackpadInfo?) -> Void)
    func stop()
}

// MARK: - Haptics (Platform)

/// A cue played on the trackpad's haptic engine.
enum Haptic: Sendable, Equatable {
    /// The lightest bump: a slide starting, a scrub step, a resting finger arming the top edge.
    case tick
    /// A level crossing a detent.
    case detent
    /// A stepped level landing on a quarter.
    case mark
    /// A level reaching an end, or a wall.
    case limit
    /// A discrete action carried out (a tap, a flick, a corner).
    case confirm
}

/// Plays haptics. Safe to call from any thread; never blocks the caller for long (the actuator is opened, actuated and
/// closed per cue).
protocol HapticOutput: AnyObject, Sendable {
    func play(_ haptic: Haptic)
    func configure(_ feedback: FeedbackSettings)
}

// MARK: - Volume and brightness (Levels)

/// The current outputs, for the menu and the main window.
struct LevelReadout: Sendable, Equatable {
    var volume: Double?
    var muted = false
    /// The output device's name; nil when unknown.
    var output: String?
    var brightness: Double?
    var nits: Double?
    var boostOn = false
}

/// Turns edge slides and the keyboard's volume and brightness keys into output changes, haptics and level displays.
/// Every call comes on the engine's serial queue, never the main thread; it must not block on the main thread.
/// It reports HUD updates through the sink it was created with.
protocol LevelControlling: AnyObject, Sendable {
    /// An edge event from the gesture pipeline. `activationLead` is the pipeline's `activationLead` (how long the
    /// finger rested before the first move); `time` is the frame clock in milliseconds.
    func handle(_ event: EdgeEvent, activationLead: Double, at time: Double)
    /// A volume or brightness key: one step up or down. Returns false when the key is not Edgewise's to handle.
    func key(_ action: EdgeAction, up: Bool, at time: Double) -> Bool
    func toggleMute()
    func configure(_ settings: Settings)
    /// A slide is running.
    var isSliding: Bool { get }
    /// Ends whatever runs, keeping the values reached.
    func cancelAll()
    func readout() -> LevelReadout
}

// MARK: - Media (Media)

enum MediaResult: Sendable, Equatable {
    /// Sent. For a skip or seek, where playback should now be (seconds), if known.
    case done(position: Double?)
    /// Not sent, with a short reason for the HUD ("Nothing is playing").
    case unavailable(String)
}

/// Controls whatever app is playing and reports what plays.
protocol MediaControlling: AnyObject, Sendable {
    /// Starts watching. `onChange` runs on the main actor whenever what plays changes (item, play state, position
    /// after a seek, artwork); nil when nothing plays.
    func start(onChange: @escaping @MainActor @Sendable (NowPlaying?) -> Void)
    func stop()
    /// The latest report; nil when nothing plays or before the first report.
    var nowPlaying: NowPlaying? { get }
    /// Sends a command. `completion` runs on the main actor once it is known whether it went through.
    func send(_ command: MediaCommand, completion: @escaping @MainActor @Sendable (MediaResult) -> Void)
}

// MARK: - System actions (Platform)

/// Performs non-media actions and serves the top-edge switcher.
@MainActor protocol SystemActionPerforming: AnyObject {
    /// Performs `action` (not a media action and not `muteToggle`, which the engine routes elsewhere). Returns nil
    /// on success or a short reason it could not ("Needs Accessibility").
    func perform(_ action: Action) -> String?
    /// The items a top-edge scrub steps through for `mode`: for apps the current one first, for sound outputs in the
    /// system's order. Empty for tabs and for window placement (which has `placementPlan()`).
    func scrubItems(for mode: TopMode) -> [ScrubHUD.Item]
    /// The index in `items` a scrub starts on: the current sound output; 0 for anything else.
    func scrubStart(for mode: TopMode, items: [ScrubHUD.Item]) -> Int
    /// A window placement began (the finger rested in the top strip and armed): reads the window in front, works out
    /// its nine choices and what the middle does for it (fill, restore or center), and keeps it for the lift.
    func placementPlan() -> PlacementPlan
    /// The plan `placementPlan()` returned last, until the lift uses it.
    var pendingPlacement: PlacementPlan? { get }
    /// Carries out what a scrub chose: activates an app, switches the sound output to `item`, or moves `steps` tabs
    /// (positive: forward) for `.tabs`. For `.windowPlacement`, `steps` is the choice (as `commitPlacement`) and the
    /// window moves without a glide. Returns nil on success or a short reason.
    func commitScrub(_ mode: TopMode, item: ScrubHUD.Item?, steps: Int) -> String?
    /// Places the window kept by `placementPlan()` as choice `index` of its plan (`PlacementPad.Choice` order: the
    /// middle, then the halves, then the quarters). `animate`: the window glides there, off the main thread (never
    /// under Reduce Motion). Returns a short reason when nothing was started; otherwise nil, and `finished` runs on
    /// the main actor once the window is there, with nil or a reason.
    func commitPlacement(
        _ index: Int, animate: Bool, finished: @escaping @MainActor @Sendable (String?) -> Void
    ) -> String?
}
