import AppKit
import EdgewiseCore
import SwiftUI

/// Renders every page of the main window (light and dark), the menu bar panel and the app icon to PNG files, offscreen
/// and with invented data: `Edgewise --snapshot-ui=<folder>`. Nothing is put on screen.
///
/// Liquid Glass and the window's sidebar material are composited by the window server and cannot be captured
/// offscreen, so snapshots draw their flat stand-ins (`isSnapshot`); layout, type, colour and content are the real
/// views'. Controls draw as in a window that is not in front.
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

        let actions = PreviewActions()
        let state = UIFixtures.state(.standard, actions: actions)
        let navigator = Navigator()
        let primer = UIFixtures.touches()

        for page in MainPage.allCases {
            navigator.page = page
            for look in Look.allCases {
                save(window(state: state, navigator: navigator, primer: primer, look: look), "page-\(page.rawValue)-\(look.rawValue)")
            }
        }
        // The map with other zones selected, to check the inspector's other forms.
        navigator.page = .gestures
        for (zone, name) in [(PadZone.top, "top"), (.corner(.topRight), "corner"), (.flick, "flick")] {
            navigator.zone = zone
            save(window(state: state, navigator: navigator, primer: primer, look: .dark), "page-gestures-\(name)-dark")
        }
        navigator.zone = .bottom(.middle)

        // Calibration through its phases.
        navigator.page = .calibration
        for fixture in UIFixtures.calibrationFixtures(actions: actions) {
            for look in Look.allCases {
                save(
                    window(state: fixture.state, navigator: navigator, primer: fixture.touches, look: look),
                    "page-calibration-\(fixture.name)-\(look.rawValue)")
            }
        }

        let troubled = UIFixtures.state(.problem, actions: actions)
        navigator.page = .overview
        save(window(state: troubled, navigator: navigator, primer: [], look: .light), "page-overview-problem-light")

        for look in Look.allCases {
            save(panel(state: state, look: look), "menu-panel-\(look.rawValue)")
        }
        save(panel(state: troubled, look: .dark), "menu-panel-problem-dark")

        save(icon(size: 512), "app-icon")
        save(statusGlyphs(), "menu-bar-glyphs")
        return written
    }

    // MARK: Surfaces

    private static func window(
        state: AppState, navigator: Navigator, primer: [LiveTouches.Snapshot], look: Look
    ) -> NSBitmapImageRep? {
        let view = MainView(state: state, navigator: navigator)
            .environment(\.isSnapshot, true)
            .environment(\.fingerPrimer, primer)
        return capture(view, size: Design.Metrics.mainWindow, look: look)
    }

    private static func panel(state: AppState, look: Look) -> NSBitmapImageRep? {
        let shape = RoundedRectangle(cornerRadius: Design.Radius.panel, style: .continuous)
        let content = MenuPanelView(state: state)
            .background(shape.fill(.background.opacity(0.94)))
            .clipShape(shape)
            .overlay(shape.strokeBorder(Palette.groupStroke, lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
            .padding(36)
            .background(Desktop())
            .environment(\.isSnapshot, true)
        let fitting = NSHostingView(rootView: content).fittingSize
        return capture(content, size: fitting, look: look)
    }

    private static func icon(size: CGFloat) -> NSBitmapImageRep? {
        guard let image = AppIconImage.image,
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// The menu bar glyph in its states, on a light and a dark bar, at 2× and 6×.
    private static func statusGlyphs() -> NSBitmapImageRep? {
        let states = [(true, false), (false, false), (true, true)]
        let view = VStack(spacing: 0) {
            ForEach([Look.light, .dark], id: \.self) { look in
                HStack(spacing: 28) {
                    ForEach(Array(states.enumerated()), id: \.offset) { _, state in
                        let glyph = Image(nsImage: StatusGlyph.image(enabled: state.0, problem: state.1))
                        HStack(spacing: 16) {
                            glyph.renderingMode(.template)
                            glyph.renderingMode(.template).resizable().interpolation(.none).frame(width: 60, height: 48)
                        }
                    }
                }
                .foregroundStyle(look == .light ? Color.black.opacity(0.85) : .white)
                .padding(20)
                .frame(maxWidth: .infinity)
                .background(look == .light ? Color(white: 0.93) : Color(white: 0.16))
            }
        }
        .frame(width: 520)
        return capture(view, size: CGSize(width: 520, height: 176), look: .light)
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
        // SwiftUI settles layout, images and the live drawing's primer over a few run loop turns.
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        host.layoutSubtreeIfNeeded()
        host.display()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        window.contentView = nil
        window.close()
        return rep
    }
}

/// A calm desktop behind the panel snapshot, so its edges and shadow read.
private struct Desktop: View {
    var body: some View {
        LinearGradient(
            colors: [Color(nsColor: NSColor(hex: 0x6E8FB8)), Color(nsColor: NSColor(hex: 0x9A86B5)),
                Color(nsColor: NSColor(hex: 0xC7A0A6))],
            startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
