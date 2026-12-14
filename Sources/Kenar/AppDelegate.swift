import AppKit
import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = AppModel()
    private let navigation = Navigation()
    private var menu: StatusMenu?
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Pointer.installSafetyNet { NSApp.terminate(nil) }
        model.launch()
        menu = StatusMenu(model: model) { [weak self] page in self?.show(page) }
        withObservationTracking({ _ = model.settings.enabled }, onChange: { [weak self] in
            Task { @MainActor in self?.trackEnabled() }
        })
        // First launch: open the window once so the app is discoverable.
        if !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            show(.home)
        }
    }

    private func trackEnabled() {
        menu?.refresh()
        withObservationTracking({ _ = model.settings.enabled }, onChange: { [weak self] in
            Task { @MainActor in self?.trackEnabled() }
        })
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.terminate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show(.home)
        return true
    }

    func show(_ page: MainView.Page) {
        navigation.page = page
        if window == nil {
            // Fixed size, no toolbar, a transparent titlebar and a clear window: the glass sidebar and pane float on it.
            let size = MainView.size
            let window = NSWindow(
                contentRect: CGRect(origin: .zero, size: size),
                styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.title = "Kenar"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.standardWindowButton(.zoomButton)?.isEnabled = false
            window.contentMinSize = size
            window.contentMaxSize = size
            window.delegate = self
            // A new autosave name: the old one stored a resizable frame of another size.
            window.setFrameAutosaveName("KenarMainWindow")
            window.setContentSize(size)
            if window.frame.origin == .zero { window.center() }
            self.window = window
        }
        if window?.contentView == nil || !(window?.contentView is NSHostingView<MainView>) {
            window?.contentView = NSHostingView(rootView: MainView(model: model, navigation: navigation))
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// A calibration step keeps the window: its Cancel button ends it.
    func windowShouldClose(_ sender: NSWindow) -> Bool { !CalibrationShield.isUp }

    func windowWillClose(_ notification: Notification) {
        // Dropping the view tree ends a calibration in progress and stops the live views; reopening rebuilds it.
        window?.contentView = nil
        model.engine.setMode(.live)
        NSApp.setActivationPolicy(.accessory)
    }
}
