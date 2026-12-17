import AppKit
import SwiftUI

/// Edgewise's main window. While it is open Edgewise is a regular app (Dock icon, menu bar, ⌘-Tab); closed, it goes back to
/// living in the menu bar only. The window is built when opened and let go when closed, so a menu bar app that is
/// mostly in the background does not keep a window's views and display link around.
@MainActor final class MainWindowController: NSObject, NSWindowDelegate {
    private let state: AppState
    let navigator = Navigator()
    private var window: NSWindow?

    init(state: AppState) {
        self.state = state
    }

    var isOpen: Bool { window?.isVisible == true }

    func show(page: MainPage? = nil) {
        if let page { navigator.page = page }
        let window = self.window ?? makeWindow()
        self.window = window
        MainMenu.installIfNeeded(state: state, controller: self)
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func close() {
        window?.performClose(nil)
    }

    private func makeWindow() -> NSWindow {
        let content = NSHostingController(rootView: MainView(state: state, navigator: navigator))
        content.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: content)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.title = "Edgewise"
        window.titleVisibility = .hidden
        window.toolbar = NSToolbar(identifier: "EdgewiseMainWindow")
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.contentMinSize = Design.Metrics.mainWindowMinimum
        window.setContentSize(Design.Metrics.mainWindow)
        window.delegate = self
        if !window.setFrameUsingName(Self.frameName) { window.center() }
        window.setFrameAutosaveName(Self.frameName)
        return window
    }

    private static let frameName = "EdgewiseMainWindow.v2"

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Let go after AppKit has finished closing it.
        Task { @MainActor [weak self] in self?.window = nil }
    }
}

/// The menus a regular app needs while the window is open: ⌘Q, ⌘W, ⌘, and the edit commands for text fields.
@MainActor enum MainMenu {
    private static var target: MenuTarget?

    static func installIfNeeded(state: AppState, controller: MainWindowController) {
        guard NSApp.mainMenu?.items.isEmpty ?? true else { return }
        let target = MenuTarget(state: state, controller: controller)
        self.target = target
        let menu = NSMenu()

        let app = NSMenu(title: "Edgewise")
        app.addItem(withTitle: "About Edgewise", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        let settings = app.addItem(withTitle: "Settings…", action: #selector(MenuTarget.showGeneral), keyEquivalent: ",")
        settings.target = target
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Edgewise", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = app.addItem(
            withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        let quit = app.addItem(withTitle: "Quit Edgewise", action: #selector(MenuTarget.quit), keyEquivalent: "q")
        quit.target = target
        menu.addItem(submenu: app, title: "Edgewise")

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        menu.addItem(submenu: edit, title: "Edit")

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(submenu: window, title: "Window")
        NSApp.windowsMenu = window

        NSApp.mainMenu = menu
    }

    @MainActor private final class MenuTarget: NSObject {
        let state: AppState
        weak var controller: MainWindowController?

        init(state: AppState, controller: MainWindowController) {
            self.state = state
            self.controller = controller
        }

        @objc func showGeneral() { controller?.show(page: .general) }
        @objc func quit() { state.actions?.quit() }
    }
}

private extension NSMenu {
    func addItem(submenu: NSMenu, title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        addItem(item)
    }
}
