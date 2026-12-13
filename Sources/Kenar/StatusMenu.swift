import AppKit
import KenarCore

/// The menu bar item. A click opens the glass panel; a right-click (or control-click) opens a small menu that
/// always works, so quitting never depends on the panel.
@MainActor final class StatusMenu: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let model: AppModel
    private let open: (MainView.Page) -> Void
    private let panel: MenuPanelController

    init(model: AppModel, open: @escaping (MainView.Page) -> Void) {
        self.model = model
        self.open = open
        panel = MenuPanelController(model: model, open: open)
        super.init()
        if let button = item.button {
            button.image = Self.icon
            button.toolTip = "Kenar"
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        refresh()
    }

    static var icon: NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let symbol = NSImage(systemSymbolName: "slider.vertical.3", accessibilityDescription: "Kenar")?
            .withSymbolConfiguration(config)
        symbol?.isTemplate = true
        return symbol
    }

    func refresh() {
        item.button?.appearsDisabled = !model.settings.enabled
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            panel.close()
            let menu = fallbackMenu()
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
        } else {
            panel.toggle(from: sender)
        }
    }

    private func fallbackMenu() -> NSMenu {
        let menu = NSMenu()
        let toggle = NSMenuItem(title: "Edge Sliders", action: #selector(toggleEnabled), keyEquivalent: "")
        toggle.target = self
        toggle.state = model.settings.enabled ? .on : .off
        menu.addItem(toggle)
        menu.addItem(.separator())
        let show = NSMenuItem(title: "Open Kenar…", action: #selector(openHome), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Kenar", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        return menu
    }

    @objc private func toggleEnabled() {
        model.settings.enabled.toggle()
        refresh()
    }

    @objc private func openHome() { open(.home) }
    @objc private func quit() { NSApp.terminate(nil) }
}
