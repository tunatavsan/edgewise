import EdgewiseCore
import SwiftUI

/// Calibration: fits the gestures to the user's hand. The page follows `AppState.calibration` through its phases:
/// the plan, a step in progress, the analysis, the result, or what went wrong.
struct CalibrationPage: View {
    let state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let phase = state.calibration
        SettingsPage(title: "Calibration", subtitle: subtitle(phase), maxWidth: 820) {
            ZStack(alignment: .top) {
                content(phase)
                    .id(Kind(phase))
                    .transition(.opacity)
            }
            .animation(Motion.adaptive(.smooth(duration: 0.3), reduceMotion: reduceMotion), value: Kind(phase))
        }
    }

    @ViewBuilder private func content(_ phase: CalibrationPhase) -> some View {
        switch phase {
        case .idle: CalibrationIntroView(state: state)
        case .running(let progress): CalibrationRunView(state: state, progress: progress)
        case .analysing: CalibrationAnalysingView()
        case .result(let result): CalibrationResultView(state: state, result: result)
        case .failed(let message): CalibrationFailedView(state: state, message: message)
        }
    }

    private func subtitle(_ phase: CalibrationPhase) -> String {
        switch phase {
        case .idle, .failed: "Tune the zones to how you touch the trackpad."
        case .running, .analysing: "Gestures are paused while you calibrate. Nothing changes until you apply the result."
        case .result(let result):
            result.improves ? "Nothing changes until you apply it." : "Nothing needs to change."
        }
    }

    /// The phase without its payload: what decides which view shows.
    private enum Kind: Hashable {
        case idle, running, analysing, result, failed

        init(_ phase: CalibrationPhase) {
            switch phase {
            case .idle: self = .idle
            case .running: self = .running
            case .analysing: self = .analysing
            case .result: self = .result
            case .failed: self = .failed
            }
        }
    }
}
