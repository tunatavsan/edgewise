import AppKit
import QuartzCore
import SwiftUI

/// A borderless panel that can take the keyboard without activating Edgewise, so the app the user works in stays in
/// front while the panel is open.
final class MenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Opens and closes the menu bar panel under the status item: Liquid Glass, a short spring in, a quick fade out, and
/// gone on a click elsewhere, Escape, or switching apps.
@MainActor final class MenuPanelController: NSObject, NSWindowDelegate {
    private let state: AppState
    private var panel: MenuPanel?
    private var glass: NSGlassEffectView?
    private var hosting: NSHostingView<AnyView>?
    private weak var anchor: NSStatusBarButton?
    private var monitors: [Any] = []
    private var contentSize = CGSize(width: Design.Metrics.menuPanelWidth, height: 420)
    private var closing = false

    init(state: AppState) {
        self.state = state
    }

    var isOpen: Bool { panel?.isVisible == true && !closing }

    func toggle(from button: NSStatusBarButton) {
        isOpen ? close() : open(from: button)
    }

    func open(from button: NSStatusBarButton) {
        let panel = self.panel ?? makePanel()
        anchor = button
        closing = false
        panel.setFrame(frame(for: contentSize, under: button), display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        button.highlight(true)
        animateIn()
        watchForDismissal()
    }

    func close(animated: Bool = true) {
        guard let panel, panel.isVisible, !closing else { return }
        closing = true
        stopWatching()
        anchor?.highlight(false)
        guard animated, !reduceMotion else {
            finishClosing()
            return
        }
        if let layer = glass?.layer {
            let shrink = CABasicAnimation(keyPath: "transform")
            shrink.toValue = NSValue(caTransform3D: transform(scale: 0.98, lift: 3, in: layer))
            shrink.duration = Motion.panelCloseDuration
            shrink.timingFunction = CAMediaTimingFunction(name: .easeIn)
            shrink.fillMode = .forwards
            shrink.isRemovedOnCompletion = false
            layer.add(shrink, forKey: "close")
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.panelCloseDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { self.finishClosing() }
        }
    }

    private func finishClosing() {
        panel?.orderOut(nil)
        glass?.layer?.removeAllAnimations()
        closing = false
    }

    // MARK: Building

    private func makePanel() -> MenuPanel {
        let panel = MenuPanel(
            contentRect: CGRect(origin: .zero, size: contentSize),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        // After isFloatingPanel, whose setter resets the level.
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.delegate = self

        let view = MenuPanelView(state: state, dismiss: { [weak self] in self?.close(animated: false) })
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { [weak self] size in self?.resize(to: size) }
        let hosting = NSHostingView(rootView: AnyView(view))
        hosting.sizingOptions = []
        let glass = NSGlassEffectView()
        glass.cornerRadius = Design.Radius.panel
        glass.style = .regular
        glass.contentView = hosting
        glass.wantsLayer = true
        let container = NSView(frame: CGRect(origin: .zero, size: contentSize))
        container.wantsLayer = true
        glass.frame = container.bounds
        glass.autoresizingMask = [.width, .height]
        container.addSubview(glass)
        panel.contentView = container

        self.panel = panel
        self.glass = glass
        self.hosting = hosting
        return panel
    }

    /// Keeps the top edge under the menu bar while the content grows or shrinks (a problem appears, music stops).
    private func resize(to size: CGSize) {
        let size = CGSize(width: ceil(size.width), height: ceil(size.height))
        guard size != contentSize, size.width > 0, size.height > 0 else { return }
        contentSize = size
        guard let panel, let anchor, panel.isVisible else { return }
        panel.setFrame(frame(for: size, under: anchor), display: true)
        panel.invalidateShadow()
    }

    private func frame(for size: CGSize, under button: NSStatusBarButton) -> CGRect {
        guard let window = button.window else { return CGRect(origin: .zero, size: size) }
        let item = window.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let margin = Design.Space.s
        var x = item.midX - size.width / 2
        x = min(max(x, screen.minX + margin), screen.maxX - size.width - margin)
        let y = item.minY - Design.Space.xs - size.height
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    // MARK: Motion

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func animateIn() {
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.12 : 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
        guard !reduceMotion, let layer = glass?.layer else { return }
        layer.removeAllAnimations()
        let spring = CASpringAnimation(perceptualDuration: Motion.panelDuration, bounce: Motion.panelBounce)
        spring.keyPath = "transform"
        spring.fromValue = NSValue(caTransform3D: transform(scale: 0.94, lift: 8, in: layer))
        spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        layer.transform = CATransform3DIdentity
        layer.add(spring, forKey: "open")
    }

    /// Scaled about the panel's top centre and lifted towards the menu bar, whatever the layer's anchor and flip.
    private func transform(scale: CGFloat, lift: CGFloat, in layer: CALayer) -> CATransform3D {
        let bounds = layer.bounds
        let flipped = layer.isGeometryFlipped
        let pivot = CGPoint(
            x: bounds.width / 2 - layer.anchorPoint.x * bounds.width,
            y: (flipped ? 0 : bounds.height) - layer.anchorPoint.y * bounds.height)
        var t = CATransform3DMakeTranslation(-pivot.x, -pivot.y, 0)
        t = CATransform3DConcat(t, CATransform3DMakeScale(scale, scale, 1))
        t = CATransform3DConcat(t, CATransform3DMakeTranslation(pivot.x, pivot.y + (flipped ? -lift : lift), 0))
        return t
    }

    // MARK: Dismissal

    private func watchForDismissal() {
        stopWatching()
        // Clicks in other apps; clicks on the status item come back through its button instead.
        if let outside = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            })
        {
            monitors.append(outside)
        }
        if let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            let isEscape = event.keyCode == 53
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard isEscape, let self, self.isOpen, self.panel?.isKeyWindow == true else { return false }
                self.close()
                return true
            }
            return consumed ? nil : event
        }) {
            monitors.append(escape)
        }
    }

    private func stopWatching() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    func windowDidResignKey(_ notification: Notification) {
        // Another app came forward, or Edgewise's own window opened.
        close()
    }
}
