import AppKit
import KenarCore

/// Runs calibration: owns the `CalibrationSession`, publishes `AppState.calibration`, plays the per-attempt haptics,
/// keeps the window on top behind a `CalibrationShield`, saves the recording and applies the result.
///
/// Contract (fixed): the initializer and the `CalibrationRunning` conformance. The body is the calibration feature's.
final class CalibrationController: CalibrationRunning, @unchecked Sendable {
    /// `window` returns the main window while it is open (the calibration page lives there), else nil.
    @MainActor init(state: AppState, haptics: HapticOutput, window: @escaping @MainActor () -> NSWindow?) {}

    var isRunning: Bool { false }

    func feed(_ frame: Frame) {}

    @MainActor func handle(_ command: CalibrationCommand) {}
}
