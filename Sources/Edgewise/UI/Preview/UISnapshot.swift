import AppKit
import EdgewiseCore
import SwiftUI

/// Renders the window in each of its modes and states (light and dark) to PNG files, offscreen and with invented
/// data: `Edgewise --snapshot-ui=<folder>`. Nothing is put on screen.
///
/// Liquid Glass and the window's toolbar are composited by the window server and cannot be captured offscreen, so
/// snapshots draw flat stand-ins (`isSnapshot`), including a plain title bar with the traffic lights where macOS puts
/// them; layout, type, colour and content are the real views'. Controls draw as in a window that is not in front.
@MainActor enum UISnapshot {
    enum Look: String, CaseIterable {
        case light, dark

        var appearance: NSAppearance? { NSAppearance(named: self == .light ? .aqua : .darkAqua) }
    }

    /// Writes the PNGs and returns their names.
    @discardableResult
    static func render(to folder: URL) -> [String] {
        _ = NSApplication.shared
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var written: [String] = []
        func save(_ image: NSBitmapImageRep?, _ name: String) {
            guard let data = image?.representation(using: .png, properties: [:]) else { return }
            let url = folder.appendingPathComponent(name + ".png")
            if (try? data.write(to: url)) != nil { written.append(url.lastPathComponent) }
        }
        func shoot(
            _ name: String, _ state: AppState, _ navigator: Navigator, touches: [LiveTouches.Snapshot] = [],
            looks: [Look] = Look.allCases
        ) {
            for look in looks {
                save(window(state: state, navigator: navigator, primer: touches, look: look), "\(name)-\(look.rawValue)")
            }
        }

        let actions = PreviewActions()

        // Gestures: the pad alone, then each kind of zone with its inspector.
        let standard = UIFixtures.state(.standard, actions: actions)
        let navigator = Navigator()
        shoot("gestures-none", standard, navigator)
        let zones: [(String, PadZone, [LiveTouches.Snapshot], [Look])] = [
            ("gestures-edge", .edge(.right), UIFixtures.slide(.right), Look.allCases),
            ("gestures-bottom", .bottom(.middle), UIFixtures.rest(at: CGPoint(x: 0.5, y: 0.06)), Look.allCases),
            ("gestures-flick", .flick, UIFixtures.flick(), [.dark]),
            ("gestures-top", .top, UIFixtures.rest(at: CGPoint(x: 0.5, y: 0.9)), [.dark]),
            ("gestures-corner", .corner(.topLeft), UIFixtures.rest(at: CGPoint(x: 0.04, y: 0.95)), Look.allCases),
        ]
        for (name, zone, touches, looks) in zones {
            navigator.selection = zone
            shoot(name, standard, navigator, touches: touches, looks: looks)
        }
        navigator.selection = .bottom(.left)
        navigator.choosing = .bottomLeftTap
        shoot("gestures-grid", standard, navigator)
        navigator.selection = nil

        let troubled = UIFixtures.state(.problem, actions: actions)
        shoot("gestures-health", troubled, navigator)
        let off = UIFixtures.state(.off, actions: actions)
        shoot("gestures-off", off, navigator, looks: [.dark])

        // Calibrate through its phases.
        navigator.mode = .calibrate
        for fixture in UIFixtures.calibrationFixtures(actions: actions) {
            shoot("calibrate-\(fixture.name)", fixture.state, navigator, touches: fixture.touches)
        }

        // Settings, scrolled to each section.
        navigator.mode = .settings
        for section in SettingsSection.allCases {
            navigator.settingsSection = section
            shoot(
                "settings-\(section.rawValue)", standard, navigator,
                looks: section == .general || section == .edges || section == .about ? Look.allCases : [.dark])
        }
        navigator.settingsSection = .general
        shoot("settings-problem", troubled, navigator, looks: [.light])

        return written
    }

    // MARK: Surfaces

    private static func window(
        state: AppState, navigator: Navigator, primer: [LiveTouches.Snapshot], look: Look
    ) -> NSBitmapImageRep? {
        let view = SnapshotWindow(state: state, navigator: navigator)
            .environment(\.isSnapshot, true)
            .environment(\.fingerPrimer, primer)
        return capture(view, size: Theme.Metrics.window, look: look)
    }

    // MARK: Capture

    /// Lays `view` out in a window that is never ordered on screen and draws it into a bitmap at 2×.
    private static func capture<V: View>(_ view: V, size: CGSize, look: Look) -> NSBitmapImageRep? {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = look.appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // SwiftUI settles layout, scrolling, images and the live drawing's primer over a few run loop turns.
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        host.layoutSubtreeIfNeeded()
        host.display()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        window.contentView = nil
        window.close()
        return rep
    }
}

/// The window as macOS would draw it: the content under a toolbar with the traffic lights, the mode control and
/// the on/off switch. The real toolbar is AppKit's; this stands in for it in snapshots only.
private struct SnapshotWindow: View {
    let state: AppState
    let navigator: Navigator

    var body: some View {
        ZStack(alignment: .top) {
            MainView(state: state, navigator: navigator)
                .safeAreaPadding(.top, Theme.Metrics.toolbar)
            // The toolbar's scroll edge effect: content scrolled under it fades out.
            LinearGradient(
                stops: [.init(color: Ground.canvas, location: 0), .init(color: Ground.canvas, location: 0.6),
                    .init(color: Ground.canvas.opacity(0), location: 1)],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: Theme.Metrics.toolbar + Theme.Space.two)
            .allowsHitTesting(false)
            SnapshotToolbar(state: state, navigator: navigator)
        }
    }
}

private struct SnapshotToolbar: View {
    let state: AppState
    let navigator: Navigator

    var body: some View {
        ZStack {
            HStack(spacing: 8) {
                light(0xFF5F57, 0xE0443E)
                light(0xFEBC2E, 0xDEA123)
                light(0x28C840, 0x1AAB29)
                Spacer()
                Toggle("On", isOn: .constant(state.settings.enabled))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .padding(.leading, 20)
            .padding(.trailing, 16)
            Picker("Mode", selection: .constant(navigator.mode)) {
                ForEach(WindowMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        .frame(height: Theme.Metrics.toolbar)
    }

    private func light(_ fill: UInt32, _ rim: UInt32) -> some View {
        Circle()
            .fill(Color(nsColor: NSColor(hex: fill)))
            .overlay(Circle().strokeBorder(Color(nsColor: NSColor(hex: rim)), lineWidth: 0.5))
            .frame(width: 12, height: 12)
    }
}
