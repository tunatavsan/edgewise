import AppKit

/// Edgewise's whole interface, as the engine sees it: the menu bar item with its panel, and the main window. Everything
/// in it reads `state` and asks `state.actions` for anything beyond changing settings.
///
/// The engine creates one after setting `state.actions`, calls `installStatusItem()` at launch, and implements
/// `AppActions.openMainWindow()` with `showMainWindow()`.
@MainActor final class EdgewiseInterface {
    let state: AppState
    private let statusItem: StatusItemController
    private let mainWindow: MainWindowController

    init(state: AppState) {
        self.state = state
        statusItem = StatusItemController(state: state)
        mainWindow = MainWindowController(state: state)
    }

    /// Puts Edgewise's item in the menu bar. Safe to call again.
    func installStatusItem() { statusItem.install() }

    func removeStatusItem() { statusItem.remove() }

    /// Opens the main window (at `page`, if given) and brings Edgewise forward as a regular app until it closes.
    func showMainWindow(page: MainPage? = nil) {
        statusItem.panel.close(animated: false)
        mainWindow.show(page: page)
    }

    func closeMainWindow() { mainWindow.close() }

    var isMainWindowOpen: Bool { mainWindow.isOpen }

    /// Opens or closes the menu bar panel, as a click on the item does (for a global shortcut).
    func toggleMenuPanel() { statusItem.togglePanel() }

    func closeMenuPanel() { statusItem.panel.close() }
}
