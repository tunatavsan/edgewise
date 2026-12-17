import EdgewiseCore
import SwiftUI

/// The window's content: the scene of the current mode. The toolbar above it (modes, the on/off switch) is AppKit's,
/// set up by `MainWindowController`; this view only follows `navigator.mode`.
struct MainView: View {
    let state: AppState
    let navigator: Navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch navigator.mode {
            case .gestures:
                GesturesScene(state: state, navigator: navigator)
                    .transition(.opacity)
            case .calibrate:
                CalibrateScene(state: state)
                    .transition(.opacity)
            case .settings:
                SettingsScene(state: state, navigator: navigator)
                    .transition(.opacity)
            }
        }
        .animation(Motion.adaptive(.smooth(duration: 0.24), reduceMotion: reduceMotion), value: navigator.mode)
        .onChange(of: Self.isCalibrating(state.calibration)) { _, calibrating in
            // A running calibration owns the window.
            if calibrating { navigator.mode = .calibrate }
        }
    }

    static func isCalibrating(_ phase: CalibrationPhase) -> Bool {
        switch phase {
        case .running, .analysing: true
        default: false
        }
    }
}
