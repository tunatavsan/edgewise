import AppKit
import KenarCore
import SwiftUI

/// A borderless panel that can become key without activating the app, so its glass draws in full colour the
/// moment it opens.
final class MenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Shows and hides the menu bar panel under the status item.
@MainActor final class MenuPanelController {
    private let model: AppModel
    private let open: (MainView.Page) -> Void
    private var panel: MenuPanel?
    private var monitors: [Any] = []
    private var resignObserver: NSObjectProtocol?
    private var closedAt = Date.distantPast

    private static let width: CGFloat = 320
    private static let radius: CGFloat = 22

    init(model: AppModel, open: @escaping (MainView.Page) -> Void) {
        self.model = model
        self.open = open
    }

    func toggle(from button: NSStatusBarButton) {
        if panel != nil {
            close()
            return
        }
        // A click on the status item first takes key from the panel and closes it; that click must not reopen it.
        guard Date().timeIntervalSince(closedAt) > 0.25 else { return }
        show(from: button)
    }

    private func show(from button: NSStatusBarButton) {
        let view = MenuPanelView(model: model, open: open) { [weak self] in self?.close() }
        let host = NSHostingView(rootView: view)
        host.wantsLayer = true
        host.layer?.cornerRadius = Self.radius
        host.layer?.masksToBounds = true
        host.frame = CGRect(x: 0, y: 0, width: Self.width, height: 400)
        host.layoutSubtreeIfNeeded()
        let height = max(host.fittingSize.height, 200)

        let glass = NSGlassEffectView()
        glass.style = .regular
        glass.cornerRadius = Self.radius
        glass.adoptSidebarGlass()
        glass.contentView = host

        var target = CGRect(x: 0, y: 0, width: Self.width, height: height)
        if let window = button.window {
            let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
            let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
            target.origin.x = min(max(anchor.midX - Self.width / 2, visible.minX + 8), visible.maxX - Self.width - 8)
            target.origin.y = anchor.minY - height - 6
        }
        let panel = MenuPanel(
            contentRect: target, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = glass
        self.panel = panel

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = 0
        if !reduceMotion { panel.setFrame(target.offsetBy(dx: 0, dy: 8), display: false) }
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            if !reduceMotion { panel.animator().setFrame(target, display: true) }
        }

        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        if let click = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) {
            monitors.append(click)
        }
        if let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard event.keyCode == 53 else { return event }
            MainActor.assumeIsolated { self?.close() }
            return nil
        }) {
            monitors.append(escape)
        }
    }

    func close() {
        guard let old = panel else { return }
        panel = nil
        closedAt = Date()
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        NSAnimationContext.runAnimationGroup(
            { context in
                context.duration = 0.12
                old.animator().alphaValue = 0
            },
            completionHandler: {
                MainActor.assumeIsolated {
                    old.orderOut(nil)
                    // Dropping the view ends its refresh loop.
                    old.contentView = nil
                }
            })
    }
}

// MARK: - Panel content

/// The panel: header with the master switch, live levels, quick toggles and the way into the window.
struct MenuPanelView: View {
    @Bindable var model: AppModel
    let open: (MainView.Page) -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            header
            if let problem = model.status.problem {
                Banner(symbol: "xmark.octagon.fill", tint: .red, text: problem, actionTitle: "Restart") { model.restart() }
            }
            levels
            tiles
            VStack(spacing: 8) {
                Button {
                    dismiss()
                    open(.home)
                } label: {
                    Text("Open Kenar").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                HStack(spacing: 8) {
                    Button {
                        dismiss()
                        open(.calibration)
                    } label: {
                        Text("Calibrate…").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    Button {
                        dismiss()
                        open(.edges)
                    } label: {
                        Text("Edges…").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                }
            }
            Button {
                NSApp.terminate(nil)
            } label: {
                HStack(spacing: 6) {
                    Text("Quit Kenar")
                    Spacer()
                    Text("⌘Q").foregroundStyle(.tertiary)
                }
                .font(Typo.caption)
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("q")
            .padding(.horizontal, 4)
        }
        .padding(16)
        .frame(width: 320)
        .task {
            // Fresh levels while the panel is open; the loop ends when the panel's view is dropped.
            while !Task.isCancelled {
                model.refreshStatus()
                model.live.poll()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "slider.vertical.3")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 34, height: 34)
                .kenarGlass(.regular, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("Kenar").font(Typo.rowStrong)
                Text(statusLine).font(Typo.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Toggle("Edge sliders", isOn: $model.settings.enabled).toggleStyle(.switch).labelsHidden()
        }
    }

    private var statusLine: String {
        guard model.status.running else { return "Not running" }
        guard model.settings.enabled else { return "Paused" }
        return "Active"
    }

    private var levels: some View {
        Plate {
            LevelRow(action: .volume, level: model.live.volume, muted: model.live.volumeMuted, note: model.live.volume == nil ? "Fixed" : nil)
            PlateDivider()
            LevelRow(action: .brightness, level: model.live.brightness, muted: false, note: model.live.brightness == nil ? "Off" : nil)
        }
    }

    private var tiles: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                QuickTile(symbol: "hand.draw", title: "Sliders", on: model.settings.enabled, enabled: true) {
                    model.settings.enabled.toggle()
                }
                QuickTile(
                    symbol: "waveform", title: "Haptics", on: model.settings.feedback.haptics && model.status.haptics,
                    enabled: model.status.haptics
                ) { model.settings.feedback.haptics.toggle() }
                QuickTile(symbol: "rectangle.topthird.inset.filled", title: "Level HUD", on: model.settings.appearance.showHUD, enabled: true) {
                    model.settings.appearance.showHUD.toggle()
                }
            }
        }
    }
}

private struct LevelRow: View {
    let action: EdgeAction
    let level: Double?
    let muted: Bool
    let note: String?

    var body: some View {
        let tint = Theme.accent(action)
        HStack(spacing: 10) {
            Image(systemName: muted ? "speaker.slash.fill" : action.symbol)
                .font(.system(size: 14)).foregroundStyle(tint).frame(width: 20)
            Text(action.label).font(Typo.row)
            Capsule().fill(.primary.opacity(0.12)).frame(height: 6)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule().fill(tint).frame(width: proxy.size.width * min(max(level ?? 0, 0), 1))
                            .animation(Motion.live, value: level)
                    }
                }
            Text(level.map { "\(Int(($0 * 100).rounded()))%" } ?? (note ?? "–"))
                .font(Typo.value).foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                .contentTransition(.numericText(value: level ?? 0))
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(action.label)
        .accessibilityValue(level.map { "\(Int(($0 * 100).rounded())) percent" } ?? (note ?? "unavailable"))
    }
}

private struct QuickTile: View {
    let symbol: String
    let title: String
    let on: Bool
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 17, weight: .medium)).frame(height: 22)
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(on ? Color.primary : Color.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .kenarGlass(on ? .regular.tint(Color.accentColor.opacity(0.28)).interactive() : .regular.interactive(), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .accessibilityLabel(title)
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
    }
}
