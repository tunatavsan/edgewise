import EdgewiseCore
import Foundation

/// Invented calibration states for snapshots: one per phase Calibrate shows. No data from this Mac.
extension UIFixtures {
    struct CalibrationFixture {
        let name: String
        let state: AppState
        /// Touch frames the live drawing plays through before the capture.
        let touches: [LiveTouches.Snapshot]
    }

    static func calibrationFixtures(actions: PreviewActions) -> [CalibrationFixture] {
        let steps = CalibrationStep.plan(for: EdgewiseSettings())
        func progress(
            _ step: CalibrationStep, target: CalibrationTarget? = nil, targetIndex: Int = 0, targetCount: Int = 0,
            attempts: [CalibrationAttempt.Outcome] = [], secondsLeft: Double? = nil
        ) -> CalibrationPhase {
            let made = attempts.enumerated().map { index, outcome in
                CalibrationAttempt(step: step, target: target, outcome: outcome, time: 40_000 + Double(index) * 1_300)
            }
            return .running(
                CalibrationProgress(
                    steps: steps, index: steps.firstIndex(of: step) ?? 0, target: target, targetIndex: targetIndex,
                    targetCount: targetCount, attempts: made, secondsLeft: secondsLeft,
                    sentence: step == .typing ? CalibrationController.sentence : nil))
        }
        func fixture(
            _ name: String, _ phase: CalibrationPhase, touches: [LiveTouches.Snapshot] = [], calibratedAt: Date? = nil,
            trackpad: Bool = true
        ) -> CalibrationFixture {
            CalibrationFixture(
                name: name,
                state: calibrationState(
                    phase, calibratedAt: calibratedAt, touches: touches, trackpad: trackpad, actions: actions),
                touches: touches)
        }

        return [
            fixture("idle", .idle, calibratedAt: Date().addingTimeInterval(-3 * 86_400)),
            fixture(
                "edge", progress(.rightEdge, target: .edgeSlide(.right), targetIndex: 2, targetCount: 6,
                    attempts: [.hit, .hit]),
                touches: slide(.right)),
            fixture(
                "taps",
                progress(
                    .bottomTaps, target: .bottomTap(.middle), targetIndex: 4, targetCount: 9,
                    attempts: [.hit, .missed(reason: "Too slow for a tap"), .hit, .falseTrigger("Flick right"), .hit]),
                touches: rest(at: CGPoint(x: 0.52, y: 0.07))),
            fixture(
                "flicks",
                progress(.bottomFlicks, target: .bottomFlick(.right), targetIndex: 1, targetCount: 6, attempts: [.hit]),
                touches: flick()),
            fixture(
                "pointer", progress(.pointer, attempts: [.falseTrigger("Volume slide")], secondsLeft: 12.4),
                touches: scroll()),
            fixture("typing", progress(.typing, secondsLeft: 18.2), touches: palms()),
            fixture("analysing", .analysing),
            fixture("result", .result(betterResult())),
            fixture("result-same", .result(sameResult())),
            fixture("failed", .failed("No trackpad found"), trackpad: false),
        ]
    }

    /// Calibration's taps step at the moment a tap lands: the progress before it and the state after it, for the
    /// filmstrip of calibration moving on (a chip pops in, the target moves from the left third to the middle).
    static func advancingTaps(actions: PreviewActions) -> (state: AppState, from: CalibrationProgress) {
        let steps = CalibrationStep.plan(for: EdgewiseSettings())
        let index = steps.firstIndex(of: .bottomTaps) ?? 0
        let outcomes: [CalibrationAttempt.Outcome] = [.hit, .missed(reason: "Too slow for a tap"), .hit, .hit]
        func progress(_ count: Int, target: CalibrationTarget) -> CalibrationProgress {
            CalibrationProgress(
                steps: steps, index: index, target: target, targetIndex: count, targetCount: 9,
                attempts: outcomes.prefix(count).enumerated().map { offset, outcome in
                    CalibrationAttempt(
                        step: .bottomTaps, target: target, outcome: outcome, time: 40_000 + Double(offset) * 1_300)
                },
                secondsLeft: nil, sentence: nil)
        }
        let from = progress(3, target: .bottomTap(.left))
        let state = calibrationState(
            .running(progress(4, target: .bottomTap(.middle))), calibratedAt: nil, touches: [], trackpad: true,
            actions: actions)
        return (state, from)
    }

    private static func calibrationState(
        _ phase: CalibrationPhase, calibratedAt: Date?, touches: [LiveTouches.Snapshot], trackpad: Bool,
        actions: PreviewActions
    ) -> AppState {
        let state = AppState(
            defaults: ScratchDefaults(suiteName: "com.tavsan.edgewise.ui-fixture.calibration") ?? ScratchDefaults())
        state.settings.calibratedAt = calibratedAt
        state.actions = actions
        state.health = EngineHealth(
            trackpad: trackpad
                ? TrackpadInfo(name: "Built-in Trackpad", surface: .macBookPro14, multitouchID: 0, isBuiltIn: true)
                : nil,
            touchesAvailable: true, accessibility: true, mediaReader: true)
        state.calibration = phase
        return state
    }

    // MARK: Results

    private static func betterResult() -> CalibrationResult {
        var proposed = EdgewiseSettings()
        proposed.thresholds.band = 0.112
        proposed.bottom.stripHeight = 0.137
        return CalibrationResult(
            proposed: proposed,
            rows: [
                CalibrationRow(title: "Right edge slides", before: 5, after: 6, total: 6, isNegative: false),
                CalibrationRow(title: "Left edge slides", before: 4, after: 6, total: 6, isNegative: false),
                CalibrationRow(title: "Bottom taps", before: 8, after: 9, total: 9, isNegative: false),
                CalibrationRow(title: "Bottom flicks", before: 6, after: 6, total: 6, isNegative: false),
                CalibrationRow(title: "Top edge", before: 3, after: 4, total: 4, isNegative: false),
                CalibrationRow(title: "Corner double taps", before: 4, after: 4, total: 4, isNegative: false),
                CalibrationRow(title: "Mistakes with the pointer", before: 2, after: 0, total: 0, isNegative: true),
                CalibrationRow(title: "Mistakes while typing", before: 1, after: 0, total: 0, isNegative: true),
            ],
            changes: [
                CalibrationChange(name: "Edge band", before: "12.5 mm", after: "14.0 mm"),
                CalibrationChange(name: "Tap strip", before: "11.5 mm", after: "10.5 mm"),
                CalibrationChange(name: "Largest finger", before: "1.20", after: "1.35"),
                CalibrationChange(name: "Quiet after typing", before: "800 ms", after: "650 ms"),
            ],
            improves: true)
    }

    private static func sameResult() -> CalibrationResult {
        CalibrationResult(
            proposed: EdgewiseSettings(),
            rows: [
                CalibrationRow(title: "Right edge slides", before: 6, after: 6, total: 6, isNegative: false),
                CalibrationRow(title: "Left edge slides", before: 6, after: 6, total: 6, isNegative: false),
                CalibrationRow(title: "Bottom taps", before: 9, after: 9, total: 9, isNegative: false),
                CalibrationRow(title: "Bottom flicks", before: 5, after: 5, total: 6, isNegative: false),
                CalibrationRow(title: "Top edge", before: 4, after: 4, total: 4, isNegative: false),
                CalibrationRow(title: "Corner double taps", before: 4, after: 4, total: 4, isNegative: false),
                CalibrationRow(title: "Mistakes with the pointer", before: 0, after: 0, total: 0, isNegative: true),
                CalibrationRow(title: "Mistakes while typing", before: 0, after: 0, total: 0, isNegative: true),
            ],
            changes: [], improves: false)
    }
}
