import Foundation
import EdgewiseCore

/// Invented calibration states for snapshots: one per phase the calibration page shows. No data from this Mac.
extension UIFixtures {
    struct CalibrationFixture {
        let name: String
        let state: AppState
        /// Touch frames the live drawing plays through before the capture.
        let touches: [LiveTouches.Snapshot]
    }

    static func calibrationFixtures(actions: PreviewActions) -> [CalibrationFixture] {
        let steps = CalibrationStep.allCases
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
        func fixture(_ name: String, _ phase: CalibrationPhase, touches: [LiveTouches.Snapshot] = [],
                     calibratedAt: Date? = nil, trackpad: Bool = true) -> CalibrationFixture
        {
            CalibrationFixture(
                name: name,
                state: calibrationState(
                    phase, calibratedAt: calibratedAt, touches: touches, trackpad: trackpad, actions: actions),
                touches: touches)
        }

        return [
            fixture("idle-calibrated", .idle, calibratedAt: Date().addingTimeInterval(-3 * 86_400)),
            fixture(
                "running-taps",
                progress(
                    .bottomTaps, target: .bottomTap(.middle), targetIndex: 4, targetCount: 9,
                    attempts: [.hit, .missed(reason: "Too slow for a tap"), .hit, .falseTrigger("Flick right"), .hit]),
                touches: tap(at: CGPoint(x: 0.52, y: 0.075))),
            fixture(
                "running-edge", progress(.leftEdge, target: .edgeSlide(.left), targetIndex: 0, targetCount: 6)),
            fixture(
                "running-pointer",
                progress(.pointer, attempts: [.falseTrigger("Volume slide")], secondsLeft: 12.4),
                touches: scroll()),
            fixture("running-typing", progress(.typing, secondsLeft: 18.2), touches: palms()),
            fixture("analysing", .analysing),
            fixture("result-better", .result(betterResult())),
            fixture("result-same", .result(sameResult())),
            fixture("failed", .failed("No trackpad found"), trackpad: false),
        ]
    }

    private static func calibrationState(
        _ phase: CalibrationPhase, calibratedAt: Date?, touches: [LiveTouches.Snapshot], trackpad: Bool,
        actions: PreviewActions
    ) -> AppState {
        // Its own defaults that keep nothing: the stamp below must not reach the fixtures' shared suite.
        let state = AppState(defaults: ScratchDefaults(suiteName: "\(defaultsSuite).calibration") ?? ScratchDefaults())
        state.settings.calibratedAt = calibratedAt
        state.actions = actions
        state.health = EngineHealth(
            trackpad: trackpad
                ? TrackpadInfo(name: "Built-in Trackpad", surface: .macBookPro14, multitouchID: 0, isBuiltIn: true)
                : nil,
            touchesAvailable: true, accessibility: true, mediaReader: true)
        state.calibration = phase
        if let last = touches.last { state.live.write(last) }
        return state
    }

    // MARK: Touches

    /// A finger landing on the bottom strip, claimed by the tap.
    private static func tap(at point: CGPoint) -> [LiveTouches.Snapshot] {
        (0..<6).map { frame in
            let contact = Contact(id: 4, x: point.x, y: point.y + Double(frame) * 0.001, size: 0.7, fingerID: 2)
            return LiveTouches.Snapshot(contacts: [contact], claimedID: 4, time: 2000 + Double(frame) * 8)
        }
    }

    /// Two fingers scrolling down the middle of the pad.
    private static func scroll() -> [LiveTouches.Snapshot] {
        (0..<15).map { frame in
            let t = Double(frame) / 14
            let left = Contact(id: 6, x: 0.44, y: 0.62 - 0.12 * t, size: 0.78, fingerID: 2)
            let right = Contact(id: 7, x: 0.56, y: 0.64 - 0.12 * t, size: 0.8, fingerID: 3)
            return LiveTouches.Snapshot(contacts: [left, right], time: 3000 + Double(frame) * 8)
        }
    }

    /// Two palms resting at the bottom corners while typing.
    private static func palms() -> [LiveTouches.Snapshot] {
        (0..<4).map { frame in
            let left = Contact(id: 8, x: 0.1, y: 0.09, size: 1.7, fingerID: 7, elongation: 1.9)
            let right = Contact(id: 9, x: 0.9, y: 0.11, size: 1.6, fingerID: 7, elongation: 1.8)
            return LiveTouches.Snapshot(contacts: [left, right], time: 4000 + Double(frame) * 8)
        }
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
