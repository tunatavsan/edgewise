import AppKit
import Observation

/// Edgewise's item in the menu bar: a small trackpad with a lit edge. A click opens the panel.
@MainActor final class StatusItemController: NSObject {
    private let state: AppState
    let panel: MenuPanelController
    private var item: NSStatusItem?

    init(state: AppState) {
        self.state = state
        panel = MenuPanelController(state: state)
    }

    var isInstalled: Bool { item != nil }

    func install() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "EdgewiseStatusItem"
        if let button = item.button {
            button.target = self
            button.action = #selector(clicked(_:))
            // On press, not release, like the system's own menu bar items.
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.setAccessibilityLabel("Edgewise")
            button.toolTip = "Edgewise"
        }
        self.item = item
        refresh()
        observe()
    }

    func remove() {
        panel.close(animated: false)
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        panel.toggle(from: sender)
    }

    func togglePanel() {
        guard let button = item?.button else { return }
        panel.toggle(from: button)
    }

    private func refresh() {
        guard let button = item?.button else { return }
        button.image = StatusGlyph.image(enabled: state.settings.enabled, problem: state.health.problem != nil)
        button.appearsDisabled = !state.settings.enabled
    }

    /// Redraws the glyph when Edgewise is switched on or off or a problem comes or goes.
    private func observe() {
        withObservationTracking {
            _ = state.settings.enabled
            _ = state.health.problem
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.item != nil else { return }
                self.refresh()
                self.observe()
            }
        }
    }
}

/// The menu bar glyph, drawn as a template so macOS tints it for any menu bar and wallpaper.
enum StatusGlyph {
    static func image(enabled: Bool, problem: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { _ in
            let pad = NSRect(x: 1.75, y: 2.25, width: 16.5, height: 11.5)
            let outline = NSBezierPath(roundedRect: pad, xRadius: 2.75, yRadius: 2.75)
            outline.lineWidth = 1.5
            NSColor.black.setStroke()
            outline.stroke()
            NSColor.black.setFill()
            // The lit edge: a bar along the inside of the right edge, shorter while paused.
            let height = enabled ? pad.height - 4.6 : 2.2
            let bar = NSRect(x: pad.maxX - 4.4, y: pad.minY + 2.3, width: 2.1, height: height)
            NSBezierPath(roundedRect: bar, xRadius: 1.05, yRadius: 1.05).fill()
            if problem {
                // Knock a ring out of the corner and put a dot in it.
                let dot = NSRect(x: 13.5, y: 9.5, width: 6, height: 6)
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: dot.insetBy(dx: -1.4, dy: -1.4)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSBezierPath(ovalIn: dot).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = enabled ? "Edgewise" : "Edgewise, paused"
        return image
    }
}
