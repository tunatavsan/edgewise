import AppKit
import Observation
import SwiftUI
import os

/// Edgewise's one window. A standard titled window with a unified toolbar and full-size content: the system draws
/// the traffic lights where they belong and the toolbar's Liquid Glass; Edgewise only fills the toolbar with its mode
/// control (centred) and its on/off switch (trailing).
///
/// While the window is open Edgewise is a regular app (Dock icon, menu bar, ⌘-Tab); closed, it keeps running in the
/// background as an accessory. The window is built when opened and let go when closed, so the views and the display
/// link of the live trackpad do not linger.
@MainActor final class MainWindowController: NSObject, NSWindowDelegate, NSToolbarDelegate {
    private let state: AppState
    private let navigator: Navigator
    private var window: NSWindow?
    private var modeControl: NSSegmentedControl?
    private var powerSwitch: NSSwitch?
    private var observing = false
    private static let log = Logger(subsystem: "com.tavsan.edgewise", category: "window")

    init(state: AppState, navigator: Navigator) {
        self.state = state
        self.navigator = navigator
    }

    var isOpen: Bool { window?.isVisible == true }

    /// An accessory app that turns regular while it runs got an empty glass square on its Dock tile: the Dock did not
    /// draw the Liquid Glass icon from the bundle's asset catalog for it, though the same icon draws everywhere else.
    /// The icon the system renders for the bundle is handed to the tile instead.
    private static func giveDockIcon() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        NSApp.applicationIconImage = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    }

    func show() {
        let reused = self.window != nil
        let window = self.window ?? makeWindow()
        self.window = window
        MainMenu.installIfNeeded(state: state, navigator: navigator, controller: self)
        NSApp.setActivationPolicy(.regular)
        Self.giveDockIcon()
        if window.isMiniaturized { window.deminiaturize(nil) }
        // Ordered in even when macOS declines to make Edgewise the active app (an accessory app turning regular is not
        // always activated), so the window can never stay hidden behind a reopen that did nothing.
        window.orderFrontRegardless()
        window.makeKey()
        NSApp.activate()
        syncToolbar()
        observe()
        let frame = window.frame
        Self.log.notice(
            "window shown (\(reused ? "reused" : "new", privacy: .public)): visible \(window.isVisible, privacy: .public), on screen \(window.screen != nil, privacy: .public), frame \(Int(frame.minX)) \(Int(frame.minY)) \(Int(frame.width)) \(Int(frame.height))"
        )
    }

    func close() {
        window?.performClose(nil)
    }

    // MARK: Window

    private static let frameName = "EdgewiseWindow"

    private func makeWindow() -> NSWindow {
        let content = NSHostingController(rootView: MainView(state: state, navigator: navigator))
        // The toolbar and the title are AppKit's; the content never resizes the window.
        content.sceneBridgingOptions = []
        content.sizingOptions = []
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: Theme.Metrics.window),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered,
            defer: false)
        window.contentViewController = content
        window.title = "Edgewise"
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.toolbar = makeToolbar()
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.contentMinSize = Theme.Metrics.windowMinimum
        window.setContentSize(Theme.Metrics.window)
        window.delegate = self
        if !window.setFrameUsingName(Self.frameName) { window.center() }
        window.setFrameAutosaveName(Self.frameName)
        return window
    }

    func windowWillClose(_ notification: Notification) {
        Self.log.notice("window closed")
        // A calibration in progress cannot run without its window.
        if MainView.isCalibrating(state.calibration) { state.actions?.calibration(.cancel) }
        navigator.selection = nil
        navigator.draft = nil
        NSApp.setActivationPolicy(.accessory)
        // Let go after AppKit has finished closing it.
        Task { @MainActor [weak self] in
            self?.window = nil
            self?.modeControl = nil
            self?.powerSwitch = nil
        }
    }

    // MARK: Toolbar

    private func makeToolbar() -> NSToolbar {
        let toolbar = NSToolbar(identifier: "EdgewiseMainToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.centeredItemIdentifiers = [.mode]
        return toolbar
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, .mode, .flexibleSpace, .power]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, .mode, .power]
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        switch identifier {
        case .mode:
            let control = NSSegmentedControl(
                labels: WindowMode.allCases.map(\.title), trackingMode: .selectOne, target: self,
                action: #selector(modeChosen(_:)))
            control.segmentStyle = .automatic
            control.setAccessibilityLabel("Mode")
            for (index, mode) in WindowMode.allCases.enumerated() {
                control.setToolTip("\(mode.title) (⌘\(mode.key))", forSegment: index)
            }
            modeControl = control
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.view = control
            item.label = "Mode"
            item.visibilityPriority = .high
            return item
        case .power:
            let toggle = NSSwitch()
            toggle.target = self
            toggle.action = #selector(powerChanged(_:))
            toggle.toolTip = "Turn Edgewise on or off"
            toggle.setAccessibilityLabel("Edgewise on")
            powerSwitch = toggle
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.view = toggle
            item.label = "On"
            item.visibilityPriority = .high
            return item
        default:
            return nil
        }
    }

    @objc private func modeChosen(_ sender: NSSegmentedControl) {
        let modes = WindowMode.allCases
        guard modes.indices.contains(sender.selectedSegment) else { return }
        navigator.mode = modes[sender.selectedSegment]
    }

    @objc private func powerChanged(_ sender: NSSwitch) {
        state.settings.enabled = sender.state == .on
    }

    /// Puts the toolbar in step with the state: the mode, on or off, and modes locked while calibration runs.
    private func syncToolbar() {
        let calibrating = MainView.isCalibrating(state.calibration)
        if let modeControl {
            modeControl.selectedSegment = WindowMode.allCases.firstIndex(of: navigator.mode) ?? 0
            for (index, mode) in WindowMode.allCases.enumerated() {
                modeControl.setEnabled(!calibrating || mode == .calibrate, forSegment: index)
            }
        }
        if let powerSwitch {
            powerSwitch.state = state.settings.enabled ? .on : .off
            powerSwitch.isEnabled = !calibrating
        }
    }

    /// Follows the observed state for as long as the window is open.
    private func observe() {
        guard !observing else { return }
        observing = true
        track()
    }

    private func track() {
        guard window != nil else {
            observing = false
            return
        }
        withObservationTracking {
            _ = navigator.mode
            _ = state.settings.enabled
            _ = state.calibration
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.syncToolbar()
                self?.track()
            }
        }
    }
}

extension NSToolbarItem.Identifier {
    static let mode = NSToolbarItem.Identifier("edgewise.mode")
    static let power = NSToolbarItem.Identifier("edgewise.power")
}

/// The menus a regular app needs while the window is open: About, Settings (⌘,), Quit (⌘Q), the edit commands for
/// text fields, the modes (⌘1-3) and the window commands.
@MainActor enum MainMenu {
    private static var target: MenuTarget?

    static func installIfNeeded(state: AppState, navigator: Navigator, controller: MainWindowController) {
        guard NSApp.mainMenu?.items.isEmpty ?? true else { return }
        let target = MenuTarget(state: state, navigator: navigator, controller: controller)
        self.target = target
        let menu = NSMenu()

        let app = NSMenu(title: "Edgewise")
        app.addItem(withTitle: "About Edgewise", action: #selector(MenuTarget.showAbout), keyEquivalent: "").target = target
        app.addItem(.separator())
        app.addItem(withTitle: "Settings…", action: #selector(MenuTarget.showSettings), keyEquivalent: ",").target = target
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Edgewise", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = app.addItem(
            withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Edgewise", action: #selector(MenuTarget.quit), keyEquivalent: "q").target = target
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

        let view = NSMenu(title: "View")
        for mode in WindowMode.allCases {
            let item = view.addItem(withTitle: mode.title, action: #selector(MenuTarget.showMode(_:)), keyEquivalent: mode.key)
            item.target = target
            item.representedObject = mode.rawValue
        }
        menu.addItem(submenu: view, title: "View")

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(submenu: window, title: "Window")
        NSApp.windowsMenu = window

        NSApp.mainMenu = menu
    }

    @MainActor private final class MenuTarget: NSObject, NSMenuItemValidation {
        let state: AppState
        let navigator: Navigator
        weak var controller: MainWindowController?

        init(state: AppState, navigator: Navigator, controller: MainWindowController) {
            self.state = state
            self.navigator = navigator
            self.controller = controller
        }

        @objc func showAbout() { open(.settings, section: .about) }
        @objc func showSettings() { open(.settings, section: .general) }
        @objc func quit() { state.actions?.quit() }

        @objc func showMode(_ sender: NSMenuItem) {
            guard let raw = sender.representedObject as? String, let mode = WindowMode(rawValue: raw) else { return }
            open(mode, section: nil)
        }

        private func open(_ mode: WindowMode, section: SettingsSection?) {
            guard !MainView.isCalibrating(state.calibration) else {
                controller?.show()
                return
            }
            navigator.show(mode, section: section)
            controller?.show()
        }

        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            // Modes stay put while a calibration runs.
            if item.action == #selector(showMode(_:)) || item.action == #selector(showSettings)
                || item.action == #selector(showAbout)
            {
                return !MainView.isCalibrating(state.calibration)
            }
            return true
        }
    }
}

private extension NSMenu {
    func addItem(submenu: NSMenu, title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        addItem(item)
    }
}
