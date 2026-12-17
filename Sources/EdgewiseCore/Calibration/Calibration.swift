import Foundation

// The calibration contract. Declarations here are fixed; the bodies are filled in by the calibration feature.
//
// Calibration measures the user's hand in about two minutes, answers every attempt at once, shows its result in
// numbers and never makes things worse:
// - Positive steps ask for a gesture, attempt by attempt. Every lift in such a step is a sample, recognised or not.
// - Negative steps ask for ordinary use (the pointer, typing) and count what Edgewise would have done by mistake.
// - The analysis derives candidate settings from the samples, then replays the whole recording through
//   `GesturePipeline` under the current, the candidate and the default settings. Score = hits − 3 × false triggers.
//   A proposal that scores below the current settings is never offered.

/// One step of calibration.
public enum CalibrationStep: String, Sendable, Codable, CaseIterable {
    /// Slide up and down along the right edge.
    case rightEdge
    /// Slide up and down along the left edge.
    case leftEdge
    /// Tap the bottom strip: left, middle, right.
    case bottomTaps
    /// Flick sideways in the bottom strip, where the taps go: right, then left.
    case bottomFlicks
    /// Rest a finger at the top edge, then slide sideways (only while the top edge does something).
    case topScrub
    /// Double-tap each top corner (only while corners are on).
    case cornerTaps
    /// Use the pointer as usual for a while: click, drag, scroll with two fingers, move along the edges.
    case pointer
    /// Type a sentence with the hands resting as usual.
    case typing

    /// A positive step asks for a gesture; a negative one asks for ordinary use.
    public var isPositive: Bool { self != .pointer && self != .typing }

    /// Seconds a negative step runs; nil for a positive step, which ends after its last target.
    public var duration: Double? {
        switch self {
        case .pointer: 20
        case .typing: 25
        default: nil
        }
    }

    /// Short name ("Right edge").
    public var title: String {
        switch self {
        case .rightEdge: "Right edge"
        case .leftEdge: "Left edge"
        case .bottomTaps: "Bottom taps"
        case .bottomFlicks: "Bottom flicks"
        case .topScrub: "Top edge"
        case .cornerTaps: "Corners"
        case .pointer: "Everyday use"
        case .typing: "Typing"
        }
    }

    /// The steps for these settings, in order. A step whose gestures are all off is left out: an edge set to `.off`,
    /// taps or flicks turned off, the top mode `.off`, corners off.
    public static func plan(for settings: Settings) -> [CalibrationStep] {
        CalibrationPlan.steps(for: settings)
    }

    /// What this step asks for, one entry per attempt, in order; empty for a negative step. Edges: 6 slides each.
    /// Taps: left ×3, middle ×3, right ×3. Flicks: right ×3, left ×3. Top: 4 scrubs. Corners: top-left ×2,
    /// top-right ×2.
    public func targets(for settings: Settings) -> [CalibrationTarget] {
        CalibrationPlan.targets(for: self, settings: settings)
    }
}

/// What one attempt of a positive step should be.
public enum CalibrationTarget: Sendable, Equatable, Hashable {
    case edgeSlide(Edge)
    case bottomTap(BottomZone)
    case bottomFlick(SwipeDirection)
    case topScrub
    case cornerDoubleTap(Corner)
}

/// What one touch in a step came to, for the chip under the drawing.
public struct CalibrationAttempt: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        /// The current settings recognised the target.
        case hit
        /// An attempt of a positive step the current settings did not recognise, with the reason in plain words
        /// ("Started too far from the edge", "Too slow for a tap").
        case missed(reason: String)
        /// A gesture fired that the step did not ask for, named in plain words ("Bottom tap", "Volume slide").
        case falseTrigger(String)
    }

    public var step: CalibrationStep
    /// The target the attempt counted for; nil in a negative step.
    public var target: CalibrationTarget?
    public var outcome: Outcome
    /// Frame clock, milliseconds.
    public var time: Double

    public init(step: CalibrationStep, target: CalibrationTarget?, outcome: Outcome, time: Double) {
        self.step = step
        self.target = target
        self.outcome = outcome
        self.time = time
    }
}

/// Records a calibration and says, touch by touch, how the current settings did. A value type with no thread of its
/// own: the caller feeds it from one queue. It never performs anything.
public struct CalibrationSession: Sendable {
    private var core: CalibrationSessionCore

    public init(settings: Settings, surface: Surface, steps: [CalibrationStep]) {
        core = CalibrationSessionCore(settings: settings, surface: surface, steps: steps)
    }

    public var steps: [CalibrationStep] { core.steps }
    /// Index of the current step; equals `steps.count` once finished.
    public var stepIndex: Int { core.stepIndex }
    public var step: CalibrationStep? { stepIndex < steps.count ? steps[stepIndex] : nil }
    /// The target of the current attempt in a positive step; nil in a negative step or when finished.
    public var target: CalibrationTarget? { core.target }
    /// Position of `target` in the step's targets (0-based) and how many there are; 0 and 0 in a negative step.
    public var targetIndex: Int { core.targetIndex }
    public var targetCount: Int { core.targetCount }
    /// The current step's attempts, oldest first.
    public var attempts: [CalibrationAttempt] { core.attempts }
    /// Seconds a timed step has left at the last fed frame; nil for a positive step.
    public var secondsLeft: Double? { core.secondsLeft }
    public var isFinished: Bool { stepIndex >= steps.count }
    /// The contact a recognised gesture is following right now, for highlighting it in the drawing.
    public var activeContactID: Int? { core.activeContactID }

    /// Feeds one frame; returns the attempts it completed. A positive step moves on by itself after its last target
    /// (a short pause first, `CalibrationSessionCore.stepPause`), a timed step when its time is up.
    public mutating func feed(_ frame: Frame) -> [CalibrationAttempt] { core.feed(frame) }

    /// Throws away the current step's frames and attempts and starts it again.
    public mutating func redoStep() { core.redoStep() }

    /// Leaves the current step as it is and moves to the next.
    public mutating func skipStep() { core.skipStep() }

    /// Everything fed, each frame labelled with its step's raw value, in the format edgewise-lab replays.
    public func recording() -> Recording { core.recording() }
}

/// One setting the proposal changes, in words and units ("Edge band", "15.0 mm" → "12.5 mm").
public struct CalibrationChange: Sendable, Equatable {
    public var name: String
    public var before: String
    public var after: String

    public init(name: String, before: String, after: String) {
        self.name = name
        self.before = before
        self.after = after
    }
}

/// One line of the result: how a kind of attempt did before and after.
public struct CalibrationRow: Sendable, Equatable {
    /// "Right edge slides", "Bottom taps", "Mistakes while typing".
    public var title: String
    /// Positive rows: attempts recognised. Negative rows: false triggers.
    public var before: Int
    public var after: Int
    /// Positive rows: attempts made. Negative rows: 0.
    public var total: Int
    public var isNegative: Bool

    public init(title: String, before: Int, after: Int, total: Int, isNegative: Bool) {
        self.title = title
        self.before = before
        self.after = after
        self.total = total
        self.isNegative = isNegative
    }
}

public struct CalibrationResult: Sendable, Equatable {
    /// The settings to apply: the current ones with the measured values changed (and `calibratedAt` left as it is;
    /// the app stamps it when applying).
    public var proposed: Settings
    public var rows: [CalibrationRow]
    public var changes: [CalibrationChange]
    /// The proposal scores above the current settings. When false the app offers no Apply, only the numbers.
    public var improves: Bool
    /// The settings the analysis started from: what `proposed` is compared with to find the values it changes.
    public var baseline: Settings
    /// False when the recording holds neither everyday pointer use nor typing: nothing then says what a wider surface
    /// would fire by mistake, so the proposal widens nothing and the page says what was not measured.
    public var everydayUseMeasured: Bool

    public init(
        proposed: Settings, rows: [CalibrationRow], changes: [CalibrationChange], improves: Bool,
        baseline: Settings? = nil, everydayUseMeasured: Bool = true
    ) {
        self.proposed = proposed
        self.rows = rows
        self.changes = changes
        self.improves = improves
        self.baseline = baseline ?? proposed
        self.everydayUseMeasured = everydayUseMeasured
    }

    /// `settings` with only the calibration values this result changes put in, and `calibratedAt` set. Whatever else
    /// was changed since the analysis began (the top mode, the power switch) stays as it is now.
    public func applying(to settings: Settings, at date: Date) -> Settings {
        var merged = settings
        for knob in CalibrationKnob.allCases where knob.value(proposed) != knob.value(baseline) {
            knob.set(knob.value(proposed), in: &merged)
        }
        merged.calibratedAt = date
        return merged
    }
}

public enum CalibrationAnalysis {
    /// Derives candidate settings from a calibration recording and returns the best one that never scores below
    /// `current`. Pure and deterministic; may take up to a second for a full recording.
    public static func analyze(_ recording: Recording, current: Settings) -> CalibrationResult {
        CalibrationAnalyzer(recording: recording, current: current).run()
    }
}

extension Recording {
    /// Whether a calibration session made this recording: its settings line, a redo line, or frames labelled with a
    /// calibration step (not `typing`, which the v1 probe recordings use too).
    public var isCalibration: Bool {
        if calibrationSettings != nil || events.contains(where: { $0.kind == Self.redoKind }) { return true }
        let labels = Set(CalibrationStep.allCases.filter { $0 != .typing }.map(\.rawValue))
        return frames.contains { labels.contains($0.step) }
    }
}
