import AppKit
import EdgewiseCore
import SwiftUI

/// Renders the window in each of its modes and states (light and dark) to PNG files, offscreen and with invented
/// data: `Edgewise --snapshot-ui=<folder>`. Nothing is put on screen. Motion cannot be seen in a still, so the
/// window's main motions are also drawn as filmstrips (`filmstrip-*.png`): frames along the change, each with its time.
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
            // The finger rests beside the word, as a thumb on the strip usually does; `gestures-touch` puts one on it.
            ("gestures-bottom", .bottom(.middle), UIFixtures.rest(at: CGPoint(x: 0.585, y: 0.06)), Look.allCases),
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
        // A finger right on a zone's word: the word stays legible above the finger's light.
        shoot("gestures-touch", standard, navigator, touches: UIFixtures.rest(at: CGPoint(x: 0.5, y: 0.04)))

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

        // Filmstrips of the main motions.
        navigator.mode = .gestures
        navigator.selection = .bottom(.middle)
        save(
            filmstrip(
                "Inspector opening", curves: [("panel", Motion.panel), ("select", Motion.select)],
                scene: .inspectorOpens, state: standard, navigator: navigator), "filmstrip-inspector-open")
        navigator.selection = .flick
        save(
            filmstrip(
                "Zone select: right edge to the bottom flick",
                curves: [("select", Motion.select), ("swap", Motion.swap)], scene: .zoneChanges(from: .edge(.right)),
                state: standard, navigator: navigator), "filmstrip-zone-select")
        navigator.selection = nil
        navigator.mode = .calibrate
        save(
            filmstrip(
                "Mode switch: Gestures to Calibrate", curves: [("mode", Motion.mode)],
                scene: .modeChanges(from: .gestures), state: standard, navigator: navigator), "filmstrip-mode-switch")
        let advancing = UIFixtures.advancingTaps(actions: actions)
        save(
            filmstrip(
                "Calibration moving on: a tap lands", curves: [("target", Motion.target), ("swap", Motion.swap),
                    ("pop", Motion.pop), ("level", Motion.level)],
                scene: .calibrationAdvances(from: advancing.from), state: advancing.state, navigator: navigator),
            "filmstrip-calibration-step")
        save(
            filmstrip(
                "The attempt chip popping in, close up",
                curves: [("pop", Motion.pop), ("level", Motion.level), ("target", Motion.target)],
                scene: .calibrationAdvances(from: advancing.from), state: advancing.state, navigator: navigator,
                crop: CGRect(x: 160, y: 560, width: 800, height: 130), cellWidth: 1000, columns: 2),
            "filmstrip-attempt-chip")
        navigator.mode = .gestures

        return written
    }

    // MARK: Filmstrips

    /// Eight frames of one motion, evenly spaced from its start until its slowest curve has arrived (within 1 % for
    /// good), in a grid with the time under each frame and how far the first curve has come. Dark, like the window
    /// most of the time.
    private static func filmstrip(
        _ title: String, curves: [(name: String, curve: Motion.Curve)], scene: MotionFrame.Scene, state: AppState,
        navigator: Navigator, crop: CGRect? = nil, cellWidth: CGFloat = 1000, columns: Int = 4
    ) -> NSBitmapImageRep? {
        let frames = 8
        let end = curves.map(\.curve.arrivalTime).max() ?? 0.5
        let step = (end / Double(frames - 1) / 0.01).rounded(.up) * 0.01
        let times = (0..<frames).map { Double($0) * step }
        let window = Theme.Metrics.window
        let area = crop ?? CGRect(origin: .zero, size: window)
        var shots: [CGImage] = []
        for time in times {
            guard
                let rep = Self.window(
                    state: state, navigator: navigator, primer: [], look: .dark,
                    motion: MotionFrame(scene: scene, time: time)),
                let image = rep.cgImage
            else { return nil }
            let scale = CGFloat(rep.pixelsWide) / window.width
            let pixels = CGRect(x: area.minX * scale, y: area.minY * scale, width: area.width * scale, height: area.height * scale)
            guard let cropped = image.cropping(to: pixels) else { return nil }
            shots.append(cropped)
        }

        let margin: CGFloat = 32, gap: CGFloat = 24, label: CGFloat = 44, heading: CGFloat = 96
        let cell = CGSize(width: cellWidth, height: (cellWidth * area.height / area.width).rounded())
        let rows = (frames + columns - 1) / columns
        let size = CGSize(
            width: margin * 2 + CGFloat(columns) * cell.width + CGFloat(columns - 1) * gap,
            height: heading + margin + CGFloat(rows) * (cell.height + label) + CGFloat(rows - 1) * gap)
        guard
            let sheet = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: sheet)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSColor(hex: 0x0B0C0E).setFill()
        CGRect(origin: .zero, size: size).fill()
        // Drawn top-down: a rectangle `top` points from the top.
        func flipped(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: size.height - rect.maxY, width: rect.width, height: rect.height)
        }
        let height = size.height
        func text(_ string: String, at point: CGPoint, points: CGFloat, weight: NSFont.Weight, colour: NSColor) {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: points, weight: weight), .foregroundColor: colour,
            ]
            let line = NSAttributedString(string: string, attributes: attributes)
            line.draw(at: CGPoint(x: point.x, y: height - point.y - line.size().height))
        }
        let springs = curves.map {
            "\($0.name) \(Int(($0.curve.response * 1000).rounded())) ms · damping \($0.curve.damping.formatted(.number.precision(.fractionLength(2))))"
        }
        text(title, at: CGPoint(x: margin, y: 26), points: 30, weight: .semibold, colour: NSColor(white: 0.95, alpha: 1))
        text(
            "Springs: " + springs.joined(separator: "   ") + "   ·   frames every \(Int((step * 1000).rounded())) ms",
            at: CGPoint(x: margin, y: 64), points: 19, weight: .regular, colour: NSColor(white: 0.62, alpha: 1))
        let first = curves.first?.curve ?? Motion.panel
        for (index, shot) in shots.enumerated() {
            let column = index % columns, row = index / columns
            let origin = CGPoint(
                x: margin + CGFloat(column) * (cell.width + gap), y: heading + CGFloat(row) * (cell.height + label + gap))
            let frame = flipped(CGRect(origin: origin, size: cell))
            context.cgContext.interpolationQuality = .high
            context.cgContext.draw(shot, in: frame)
            NSColor(white: 1, alpha: 0.12).setStroke()
            NSBezierPath(rect: frame.insetBy(dx: -0.5, dy: -0.5)).stroke()
            let time = times[index]
            let progress = Int((first.progress(at: time) * 100).rounded())
            text(
                "\(Int((time * 1000).rounded())) ms", at: CGPoint(x: origin.x, y: origin.y + cell.height + 9), points: 22,
                weight: .semibold, colour: NSColor(white: 0.92, alpha: 1))
            text(
                "\(curves.first?.name ?? "") \(progress) %",
                at: CGPoint(x: origin.x + 120, y: origin.y + cell.height + 12), points: 18, weight: .regular,
                colour: NSColor(white: 0.55, alpha: 1))
        }
        return sheet
    }

    // MARK: Surfaces

    private static func window(
        state: AppState, navigator: Navigator, primer: [LiveTouches.Snapshot], look: Look, motion: MotionFrame? = nil
    ) -> NSBitmapImageRep? {
        let view = SnapshotWindow(state: state, navigator: navigator)
            .environment(\.isSnapshot, true)
            .environment(\.fingerPrimer, primer)
            .environment(\.motionFrame, motion)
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
