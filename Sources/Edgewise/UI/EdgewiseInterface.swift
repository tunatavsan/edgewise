import AppKit

/// Edgewise's whole interface, as the engine sees it: one window. There is no menu bar item; the window opens at
/// launch and whenever Edgewise is opened again (Dock, Finder, Spotlight), and closing it leaves Edgewise running in
/// the background. Everything in it reads `state` and asks `state.actions` for anything beyond changing settings.
@MainActor final class EdgewiseInterface {
    let state: AppState
    let navigator = Navigator()
    private let mainWindow: MainWindowController

    init(state: AppState) {
        self.state = state
        mainWindow = MainWindowController(state: state, navigator: navigator)
    }

    /// Opens the window (in `mode`, if given) and brings Edgewise forward as a regular app until it closes.
    func showMainWindow(mode: WindowMode? = nil) {
        if let mode, !MainView.isCalibrating(state.calibration) { navigator.show(mode) }
        mainWindow.show()
    }

    func closeMainWindow() { mainWindow.close() }

    var isMainWindowOpen: Bool { mainWindow.isOpen }

    /// Whether this launch is macOS opening Edgewise at login, when it starts in the background without its window.
    /// Valid only while the app finishes launching, when the launch event is still the current Apple event.
    static var launchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
            event.eventID == kAEOpenApplication,
            let property = event.paramDescriptor(forKeyword: keyAEPropData)
        else { return false }
        return property.enumCodeValue == keyAELaunchedAsLogInItem
    }
}
