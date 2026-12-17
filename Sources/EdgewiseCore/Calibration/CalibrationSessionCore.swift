import Foundation

struct CalibrationSessionCore: Sendable {
    /// Milliseconds between the last target of a step and the next step's first frame.
    static let stepPause: Double = 600
    /// Label of frames that belong to no step.
    static let pauseLabel = "pause"

    let steps: [CalibrationStep]
    private let settings: Settings
    private let surface: Surface
    private(set) var stepIndex = 0
    private var targets: [CalibrationTarget]
    private(set) var targetIndex = 0
    private(set) var attempts: [CalibrationAttempt] = []
    private(set) var activeContactID: Int?

    private var observation: TouchObservation
    private var grouper: AttemptGrouper?
    private var frames: [RecordedFrame] = []
    /// One per redo that left a finger on the pad: which contacts were held through it.
    private var redoEvents: [RecordingEvent] = []
    /// Where the current step's frames start in `frames`, so a redo can drop them.
    private var stepFrameStart = 0
    private var stepStartTime: Double?
    private var pauseUntil: Double?
    private var frameNumber = 0

    init(settings: Settings, surface: Surface, steps: [CalibrationStep]) {
        self.steps = steps
        self.settings = settings
        self.surface = surface
        observation = TouchObservation(settings: settings, surface: surface)
        targets = []
        beginStep()
    }

    var target: CalibrationTarget? {
        guard pauseUntil == nil, targetIndex < targets.count else { return nil }
        return targets[targetIndex]
    }
    var targetCount: Int { targets.count }
    var secondsLeft: Double? {
        guard stepIndex < steps.count, let duration = steps[stepIndex].duration else { return nil }
        let elapsed = (lastFrameTime - (stepStartTime ?? lastFrameTime)) / 1000
        return max(0, duration - elapsed)
    }
    private var lastFrameTime = 0.0

    private mutating func beginStep() {
        attempts = []
        targetIndex = 0
        stepStartTime = nil
        pauseUntil = nil
        stepFrameStart = frames.count
        if stepIndex < steps.count {
            targets = steps[stepIndex].targets(for: settings)
            grouper = steps[stepIndex].isPositive ? AttemptGrouper(step: steps[stepIndex], surface: surface) : nil
        } else {
            targets = []
            grouper = nil
        }
    }

    mutating func feed(_ frame: Frame) -> [CalibrationAttempt] {
        guard stepIndex < steps.count else { return [] }
        lastFrameTime = frame.time
        if let until = pauseUntil {
            if frame.time < until {
                keepOutside(frame)
                return []
            }
            stepIndex += 1
            beginStep()
            guard stepIndex < steps.count else { return [] }
        }
        let step = steps[stepIndex]
        if stepStartTime == nil { stepStartTime = frame.time }
        if let duration = step.duration, let start = stepStartTime, frame.time - start >= duration * 1000 {
            // Time is up: this frame already belongs to the pause.
            finishStep(at: frame.time)
            if stepIndex < steps.count { keepOutside(frame) }
            return []
        }
        frames.append(record(frame, label: step.rawValue))
        let result = observation.feed(frame, label: step.rawValue)
        activeContactID = observation.activeContactID
        var completed: [CalibrationAttempt] = []

        if step.isPositive {
            for fire in result.fires where fire.touchID == nil {
                completed.append(falseAttempt(fire, step: step))
            }
            var groups: [AttemptGroup] = []
            for touch in result.done {
                if grouper?.counts(touch) == true {
                    groups += grouper?.add(touch) ?? []
                } else if let gesture = touch.fired.first {
                    completed.append(
                        CalibrationAttempt(
                            step: step, target: nil,
                            outcome: .falseTrigger(CalibrationJudge.name(of: gesture, settings: settings)),
                            time: frame.time))
                }
            }
            groups += grouper?.flush(now: frame.time) ?? []
            for group in groups where targetIndex < targets.count {
                let target = targets[targetIndex]
                completed.append(
                    CalibrationAttempt(
                        step: step, target: target,
                        outcome: CalibrationJudge.outcome(of: group, target: target, settings: settings, surface: surface),
                        time: frame.time))
                targetIndex += 1
            }
            attempts += completed
            if targetIndex >= targets.count { finishStep(at: frame.time) }
        } else {
            for fire in result.fires { completed.append(falseAttempt(fire, step: step)) }
            attempts += completed
        }
        return completed
    }

    private func falseAttempt(_ fire: ObservedFire, step: CalibrationStep) -> CalibrationAttempt {
        CalibrationAttempt(
            step: step, target: nil,
            outcome: .falseTrigger(CalibrationJudge.name(of: fire.gesture, settings: settings)), time: fire.time)
    }

    /// The step is over: the last step finishes the session, any other waits out the pause first.
    private mutating func finishStep(at time: Double) {
        if stepIndex + 1 >= steps.count {
            stepIndex = steps.count
            targets = []
            targetIndex = 0
            pauseUntil = nil
        } else {
            pauseUntil = time + Self.stepPause
        }
    }

    private mutating func keepOutside(_ frame: Frame) {
        frames.append(record(frame, label: Self.pauseLabel))
        _ = observation.feed(frame, label: Self.pauseLabel)
        activeContactID = observation.activeContactID
    }

    private mutating func record(_ frame: Frame, label: String) -> RecordedFrame {
        frameNumber += 1
        // Quantised the way `Recording.serialized()` stores it, so the recording reads back exactly as it is.
        let contacts = frame.contacts.map { contact in
            Contact(
                id: contact.id, x: Double(Float(contact.x)), y: Double(Float(contact.y)),
                size: Double(Float(contact.size)), fingerID: contact.fingerID,
                elongation: Double(Float(contact.elongation * 10) / Float(10)), lifting: contact.lifting)
        }
        let time = frame.time / 1000 * 1000
        return RecordedFrame(
            family: 109, step: label, t: time, number: frameNumber,
            frame: Frame(time: time, contacts: contacts, buttonDown: frame.buttonDown, sinceKeyPress: frame.sinceKeyPress))
    }

    mutating func redoStep() {
        guard stepIndex < steps.count else { return }
        frames.removeSubrange(stepFrameStart...)
        // The finger that stays on the pad is "crossed" here, but the recording keeps only the frames after this point,
        // where it looks like a fresh touch under the step's label. Say so, so the analysis leaves it out as well.
        let held = observation.openContactIDs
        if !held.isEmpty {
            redoEvents.append(
                RecordingEvent(
                    kind: Recording.redoKind, step: steps[stepIndex].rawValue, t: lastFrameTime / 1000 * 1000,
                    contacts: held.sorted()))
        }
        observation.markOpenCrossed()
        beginStep()
    }

    mutating func skipStep() {
        guard stepIndex < steps.count else { return }
        observation.markOpenCrossed()
        stepIndex += 1
        beginStep()
    }

    func recording() -> Recording {
        var recording = Recording(
            devices: [
                RecordingDevice(
                    family: 109, builtIn: true, widthMillimetres: surface.widthMillimetres,
                    heightMillimetres: surface.heightMillimetres)
            ], events: redoEvents, frames: frames)
        // What the gestures ran under; what a shortcut is bound to has no part in it and stays out of the file.
        var recorded = settings
        recorded.bindings = Bindings()
        recording.calibrationSettings = recorded
        return recording
    }
}
