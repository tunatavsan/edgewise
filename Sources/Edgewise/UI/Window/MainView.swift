import EdgewiseCore
import SwiftUI

/// The window's content: the scene of the current mode. The toolbar above it (modes, the on/off switch) is AppKit's,
/// set up by `MainWindowController`; this view only follows `navigator.mode`. A new mode settles into place as the old
/// one goes (`Motion.mode`).
struct MainView: View {
    let state: AppState
    let navigator: Navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionFrame) private var motionFrame

    var body: some View {
        ZStack {
            if let motionFrame, case .modeChanges(let from) = motionFrame.scene {
                // A filmstrip frame: both scenes where the change has them at that moment.
                let away = motionFrame.progress(Motion.mode)
                scene(from).modifier(SceneSettle(role: .leaving, away: away, moves: true))
                scene(navigator.mode).modifier(SceneSettle(role: .arriving, away: 1 - away, moves: true))
            } else {
                scene(navigator.mode)
                    .id(navigator.mode)
                    .transition(.settle(reduceMotion: reduceMotion))
            }
        }
        .animation(Motion.mode.animation(reduceMotion: reduceMotion), value: navigator.mode)
        .onChange(of: Self.isCalibrating(state.calibration)) { _, calibrating in
            // A running calibration owns the window.
            if calibrating { navigator.mode = .calibrate }
        }
    }

    @ViewBuilder private func scene(_ mode: WindowMode) -> some View {
        switch mode {
        case .gestures: GesturesScene(state: state, navigator: navigator)
        case .calibrate: CalibrateScene(state: state)
        case .settings: SettingsScene(state: state, navigator: navigator)
        }
    }

    static func isCalibrating(_ phase: CalibrationPhase) -> Bool {
        switch phase {
        case .running, .analysing: true
        default: false
        }
    }
}
