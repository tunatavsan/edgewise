import Foundation

// Placeholders behind the calibration contract; the calibration feature replaces this file.

enum CalibrationPlan {
    static func steps(for settings: Settings) -> [CalibrationStep] { [] }
    static func targets(for step: CalibrationStep, settings: Settings) -> [CalibrationTarget] { [] }
}

struct CalibrationSessionCore: Sendable {
    static let stepPause: Double = 600

    let steps: [CalibrationStep]
    private(set) var stepIndex = 0
    private(set) var target: CalibrationTarget?
    private(set) var targetIndex = 0
    private(set) var targetCount = 0
    private(set) var attempts: [CalibrationAttempt] = []
    private(set) var secondsLeft: Double?
    private(set) var activeContactID: Int?

    init(settings: Settings, surface: Surface, steps: [CalibrationStep]) {
        self.steps = steps
    }

    mutating func feed(_ frame: Frame) -> [CalibrationAttempt] { [] }
    mutating func redoStep() {}
    mutating func skipStep() { stepIndex = min(stepIndex + 1, steps.count) }
    func recording() -> Recording { Recording() }
}

struct CalibrationAnalyzer {
    let recording: Recording
    let current: Settings

    func run() -> CalibrationResult {
        CalibrationResult(proposed: current, rows: [], changes: [], improves: false)
    }
}
