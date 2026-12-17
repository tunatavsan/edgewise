import AppKit
import CoreImage
import EdgewiseCore
import SwiftUI

/// Renders every state of the HUD to PNG files, off screen and with invented data: `Edgewise --snapshot-hud=<folder>`.
/// Nothing is put on screen. Each picture is a whole 1512 × 982 pt screen at 2×, with a desktop behind the HUD (a
/// wallpaper, a light window, the menu bar and the notch, the Dock) so the glass has something to show. The HUD's
/// main motions are also drawn as filmstrips (`filmstrip-*.png`): frames along the change, each with its time, from
/// the same timeline that drives the screen.
///
/// Liquid Glass is composited by the window server and cannot be drawn off screen, so snapshots draw a faithful
/// stand-in made by hand from the approved mockup's recipe (the desktop blurred, darkened and saturated under a smoky
/// black, with the same rim and shadow). Snapshots only; on screen the HUD is the system's glass.
@MainActor enum HUDSnapshot {
    /// The timeline's clock in snapshots: updates are given in seconds after this.
    private static let base = 1000.0

    private typealias Step = (at: Double, update: HUDUpdate)

    /// Writes the PNGs and returns their names.
    @discardableResult
    static func render(to folder: URL) -> [String] {
        _ = NSApplication.shared
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let desk = deskImage() else { return [] }
        var looks: [GlassLook: HUDLook] = [:]
        func look(_ glass: GlassLook) -> HUDLook {
            if let kept = looks[glass] { return kept }
            var look = HUDLook(mode: .standIn, glass: glass)
            look.backdrop = frosted(desk, glass: glass).map { HUDPicture(image: $0, key: "desk-\(glass.rawValue)") }
            looks[glass] = look
            return look
        }
        var written: [String] = []
        func save(_ image: CGImage?, _ name: String) {
            guard let image, let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { return }
            let url = folder.appendingPathComponent(name + ".png")
            if (try? data.write(to: url)) != nil { written.append(url.lastPathComponent) }
        }
        func still(
            _ name: String, _ steps: [Step], at time: Double, glass: GlassLook = .dock, calm: Bool = false,
            change: (inout HUDLook) -> Void = { _ in }
        ) {
            var chosen = look(glass)
            change(&chosen)
            save(shot(frame(steps, at: time, calm: calm), desk: desk, look: chosen), name)
        }

        let visible = HUDScreen.sample.visible
        let fixtures = HUDFixtures.self

        // Volume, on the right edge.
        still("volume-peek", [(0, .level(fixtures.volume(0.4, phase: .peek)))], at: 1)
        still("volume", [(0, .level(fixtures.volume(0.62)))], at: 1)
        still("volume-airpods", [(0, .level(fixtures.volume(0.48, output: fixtures.airPods)))], at: 1)
        still("volume-muted", [(0, .level(fixtures.volume(0.48, output: fixtures.airPods, muted: true)))], at: 1)
        still(
            "volume-headphone-limit", [(0, .level(fixtures.volume(0.7, output: fixtures.headphones, cap: 0.7)))], at: 1)
        still("volume-stretch", [(0, .level(fixtures.volume(1, stretch: 0.8)))], at: 1)
        still(
            "volume-unavailable", [(0, .level(fixtures.volume(0.5, output: fixtures.display, available: false)))], at: 1)
        still(
            "volume-output-swap",
            [
                (0, .level(fixtures.volume(0.48))),
                (1, .level(fixtures.volume(0.48, output: fixtures.airPods))),
            ], at: 1.09)

        // Brightness, on the left edge.
        still("brightness", [(0, .level(fixtures.brightness(0.55, nits: fixtures.nits(level: 0.55))))], at: 1)
        still("brightness-percent", [(0, .level(fixtures.brightness(0.55, nits: nil)))], at: 1)
        still("brightness-wall-stretch", [(0, .level(fixtures.brightness(1, nits: 500, stretch: 0.6)))], at: 1)
        still(
            "brightness-xdr",
            [(0, .level(fixtures.brightness(1, nits: fixtures.nits(level: 1, boost: 0.64), boost: 0.64)))], at: 1)
        still(
            "brightness-xdr-ceiling",
            [(0, .level(fixtures.brightness(1, nits: 1000, boost: 0.82, ceiling: 1000)))], at: 1)
        still(
            "brightness-note", [(0, .level(fixtures.brightness(1, nits: 500, stretch: 0.7, note: "Battery low")))],
            at: 1)

        // The song card, above the Dock.
        still("card", [(0, .media(MediaHUD(item: fixtures.song, reason: .changed)))], at: 1.2)
        still(
            "card-paused",
            [(0, .media(MediaHUD(item: paused(fixtures.song), reason: .paused)))], at: 1.2)
        still("card-no-cover", [(0, .media(MediaHUD(item: fixtures.bare, reason: .changed)))], at: 1.2)
        still("card-live-stream", [(0, .media(MediaHUD(item: fixtures.stream, reason: .changed)))], at: 1.2)
        still("card-long-title", [(0, .media(MediaHUD(item: fixtures.longSong, reason: .changed)))], at: 1.2)
        still("card-skip-chip", skips([10, 20], start: 67), at: 0.45)
        still("card-skip-back", skips([-10], start: 67), at: 0.9)
        still(
            "card-next-slide",
            [
                (0, .media(MediaHUD(item: fixtures.song, reason: .changed))),
                (1.2, .media(MediaHUD(item: fixtures.nextSong, reason: .next, side: 1))),
            ], at: 1.32)

        // Window placement, under the notch.
        still("placement-fill", [(0, .placement(fixtures.placement(selected: 1, phase: .armed, visible: visible)))], at: 1)
        still(
            "placement-leaning-left",
            [
                (0, .placement(fixtures.placement(selected: 1, phase: .armed, visible: visible))),
                (0.8, .placement(fixtures.placement(selected: 1, lead: -0.45, visible: visible))),
            ], at: 1.6)
        still(
            "placement-left-half",
            [
                (0, .placement(fixtures.placement(selected: 1, phase: .armed, visible: visible))),
                (0.5, .placement(fixtures.placement(selected: 0, visible: visible))),
            ], at: 1.6)
        still(
            "placement-right-half",
            [
                (0, .placement(fixtures.placement(selected: 1, phase: .armed, visible: visible))),
                (0.5, .placement(fixtures.placement(selected: 2, visible: visible))),
            ], at: 1.6)
        still(
            "placement-failure",
            [
                (0, .placement(
                    fixtures.placement(selected: 1, phase: .armed, visible: visible, failure: "No window to place")))
            ], at: 1)

        // The switcher in the same strip: sound outputs and apps.
        still(
            "scrub-outputs",
            [(0, .scrub(ScrubHUD(items: fixtures.outputs, selected: 1, lead: 0, phase: .scrubbing)))], at: 1)
        still("scrub-apps", [(0, .scrub(ScrubHUD(items: fixtures.apps, selected: 2, lead: 0.3, phase: .scrubbing)))], at: 1)

        // Toasts: in the corner of a double tap, or above the Dock.
        still(
            "toast-corner-right",
            [(0, .toast(ActionToast(symbol: "speaker.slash.fill", title: "Muted", corner: .topRight)))], at: 0.8)
        still(
            "toast-corner-left",
            [(0, .toast(ActionToast(symbol: "rectangle.3.group", title: "Mission Control", corner: .topLeft)))],
            at: 0.8)
        still(
            "toast-nothing-playing",
            [(0, .media(MediaHUD(item: nil, reason: .failed("Nothing is playing"))))], at: 0.8)
        still(
            "toast-failure",
            [
                (0, .toast(
                    ActionToast(symbol: "moon.fill", title: "Do Not Disturb", failure: "Needs Accessibility access")))
            ], at: 0.8)

        // Several at once, and the looks.
        let together: [Step] = [
            (0, .level(fixtures.volume(0.62, output: fixtures.airPods))),
            (0, .level(fixtures.brightness(1, nits: fixtures.nits(level: 1, boost: 0.64), boost: 0.64))),
            (0, .media(MediaHUD(item: fixtures.song, reason: .changed))),
            (0, .placement(fixtures.placement(selected: 0, visible: visible))),
        ]
        still("together", together, at: 1.2)
        still("together-smoke", together, at: 1.2, glass: .lens)
        still("together-light", together, at: 1.2, glass: .clear)
        still("together-reduce-transparency", together, at: 1.2) { $0.mode = .solid }
        still("together-increase-contrast", together, at: 1.2) { $0.contrast = true }
        still("together-reduce-motion", together, at: 0.08, calm: true)

        // Filmstrips of the main motions.
        let ramp: [Step] = stride(from: 0.0, through: 0.42, by: 1.0 / 120).map { time in
            let share = min(time / 0.42, 1)
            let eased = share * share * (3 - 2 * share)
            return (time, .level(fixtures.volume(0.3 + 0.32 * eased, output: fixtures.airPods)))
        }
        save(
            filmstrip(
                "Volume: in from the right edge, then following the finger",
                curves: [("edge in", Motion.edgeIn)], steps: ramp,
                crop: CGRect(x: 1512 - 600, y: 236, width: 600, height: 510), desk: desk, look: look(.dock)),
            "filmstrip-volume-enter")
        save(
            filmstrip(
                "Song card: rising above the Dock, skip chip popping out and counting on",
                curves: [("card rise", Motion.cardRise), ("chip pop", Motion.chipPop)],
                steps: skips([10, 20], start: 67, gap: 0.3),
                crop: CGRect(x: 756 - 390, y: 690, width: 780, height: 292), desk: desk, look: look(.dock)),
            "filmstrip-card-rise")
        save(
            filmstrip(
                "Window placement: the strip drops under the notch, the preview glides to the left half",
                curves: [("strip drop", Motion.stripDrop), ("window move", Motion.windowMove)],
                steps: [
                    (0, .placement(fixtures.placement(selected: 1, phase: .armed, visible: visible))),
                    (0.2, .placement(fixtures.placement(selected: 1, lead: -0.4, visible: visible))),
                    (0.3, .placement(fixtures.placement(selected: 0, lead: 0, visible: visible))),
                ],
                end: 0.3 + Motion.windowMove.arrivalTime, crop: CGRect(origin: .zero, size: HUDScreen.sample.size),
                desk: desk, look: look(.dock)),
            "filmstrip-placement-drop")
        let boost: [Step] =
            [(0, .level(fixtures.brightness(1, nits: 500)))]
            + stride(from: 0.1, through: 0.3, by: 1.0 / 60).map { time in
                (time, .level(fixtures.brightness(1, nits: 500, stretch: min((time - 0.1) / 0.2, 1))))
            }
            + [(0.31, .level(fixtures.brightness(1, nits: fixtures.nits(level: 1, boost: 0.12), boost: 0.12)))]
        save(
            filmstrip(
                "Brightness: pulled past the wall, the XDR boost snaps in",
                curves: [("chip pop", Motion.chipPop), ("glide", Motion.glide), ("release", Motion.release)],
                steps: boost, start: 0.24, end: 0.31 + Motion.glide.arrivalTime, origin: 0.31,
                crop: CGRect(x: 0, y: 236, width: 600, height: 510), desk: desk, look: look(.dock)),
            "filmstrip-boost-snap")
        save(
            filmstrip(
                "Volume: the output changes from the speakers to AirPods",
                curves: [("swap", Motion.swap)],
                steps: [
                    (0, .level(fixtures.volume(0.48))),
                    (1, .level(fixtures.volume(0.48, output: fixtures.airPods))),
                ], start: 1, crop: CGRect(x: 1512 - 600, y: 236, width: 600, height: 510), desk: desk,
                look: look(.dock)),
            "filmstrip-output-swap")
        save(
            filmstrip(
                "Toast: popping out of its corner, then shrinking back into it",
                curves: [("chip pop", Motion.chipPop), ("out", Motion.out)],
                steps: [(0, .toast(ActionToast(symbol: "speaker.slash.fill", title: "Muted", corner: .topRight)))],
                end: HUDTimeline.toastHold + Motion.out.arrivalTime,
                crop: CGRect(x: 1512 - 600, y: 0, width: 600, height: 200), desk: desk, look: look(.dock)),
            "filmstrip-toast")

        // The Settings Preview sequence, through the same timeline, at one moment of each part.
        let preview: [Step] = HUDPreview.script(now: HUDFixtures.reported, visible: visible)
        for (name, time) in [
            ("volume", 1.8), ("brightness-boost", 4.2), ("card-skip", 6.7), ("placement", 8.55), ("toast", 10.0),
        ] {
            still("preview-\(name)", preview, at: time)
        }
        return written
    }

    // MARK: Scripts

    private static func paused(_ item: NowPlaying) -> NowPlaying {
        var item = item
        item.rate = 0
        return item
    }

    /// Skip taps in a row on the song card (`totals` as the engine sends them), `gap` seconds apart, the song at
    /// `start` seconds when the first lands.
    private static func skips(_ totals: [Double], start: Double, gap: Double = 0.35) -> [Step] {
        totals.enumerated().map { index, total in
            let time = Double(index) * gap
            return (
                time,
                .media(
                    MediaHUD(item: HUDFixtures.song, reason: .skipped(total: total), targetPosition: start + total + time))
            )
        }
    }

    // MARK: Frames

    private static var covers: [String: HUDPicture] = [:]

    /// The decoded cover of an update's song, the same picture every time, as on screen.
    private static func cover(for update: HUDUpdate) -> HUDPicture? {
        guard case .media(let hud) = update, let item = hud.item, let key = HUDPicture.key(for: item),
            let data = item.artwork
        else { return nil }
        if let kept = covers[key] { return kept }
        let picture = HUDArtwork.decode(data, key: key)
        covers[key] = picture
        return picture
    }

    /// Where everything stands `time` seconds in, after the steps up to then.
    private static func frame(_ steps: [Step], at time: Double, calm: Bool = false) -> HUDFrame {
        var timeline = HUDTimeline()
        timeline.calm = calm
        for step in steps where step.at <= time {
            timeline.apply(
                step.update, at: base + step.at, date: HUDFixtures.reported.addingTimeInterval(step.at),
                cover: cover(for: step.update))
        }
        timeline.advance(to: base + time)
        return timeline.frame(at: base + time)
    }

    private static func shot(_ frame: HUDFrame, desk: CGImage, look: HUDLook) -> CGImage? {
        let stage = HUDStage()
        stage.screen = .sample
        stage.look = look
        stage.show(frame)
        let size = HUDScreen.sample.size
        let view = ZStack(alignment: .topLeading) {
            Image(decorative: desk, scale: 2).resizable().frame(width: size.width, height: size.height)
            HUDStageView(stage: stage)
        }
        .frame(width: size.width, height: size.height)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return renderer.cgImage
    }

    // MARK: Filmstrips

    /// Eight frames of one motion, evenly spaced from `start` until its slowest curve has arrived (or `end`), in a
    /// grid with the time under each frame and how far the first curve has come. Times count from the first step.
    private static func filmstrip(
        _ title: String, curves: [(name: String, curve: Motion.Curve)], steps: [Step], start: Double = 0,
        end: Double? = nil, origin: Double? = nil, crop: CGRect, desk: CGImage, look: HUDLook,
        cellWidth: CGFloat = 1000, columns: Int = 4
    ) -> CGImage? {
        let frames = 8
        let last = end ?? (start + (curves.map(\.curve.arrivalTime).max() ?? 0.5))
        let step = ((last - start) / Double(frames - 1) / 0.01).rounded(.up) * 0.01
        let times = (0..<frames).map { start + Double($0) * step }
        // The first curve's change starts at `origin`, or with the first step at or after `start`.
        let origin = origin ?? steps.map(\.at).filter { $0 >= start - 1e-9 }.min() ?? start
        var shots: [CGImage] = []
        for time in times {
            guard let image = shot(frame(steps, at: time), desk: desk, look: look),
                let cropped = image.cropping(
                    to: CGRect(x: crop.minX * 2, y: crop.minY * 2, width: crop.width * 2, height: crop.height * 2))
            else { return nil }
            shots.append(cropped)
        }

        let margin: CGFloat = 32, gap: CGFloat = 24, label: CGFloat = 44, heading: CGFloat = 96
        let cell = CGSize(width: cellWidth, height: (cellWidth * crop.height / crop.width).rounded())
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
        func text(_ string: String, at point: CGPoint, points: CGFloat, weight: NSFont.Weight, colour: NSColor) {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: points, weight: weight), .foregroundColor: colour,
            ]
            let line = NSAttributedString(string: string, attributes: attributes)
            line.draw(at: CGPoint(x: point.x, y: size.height - point.y - line.size().height))
        }
        let springs = curves.map {
            "\($0.name) \(Int(($0.curve.response * 1000).rounded())) ms · damping \($0.curve.damping.formatted(.number.precision(.fractionLength(2))))"
        }
        text(title, at: CGPoint(x: margin, y: 26), points: 30, weight: .semibold, colour: NSColor(white: 0.95, alpha: 1))
        text(
            "Springs: " + springs.joined(separator: "   ") + "   ·   frames every \(Int((step * 1000).rounded())) ms",
            at: CGPoint(x: margin, y: 64), points: 19, weight: .regular, colour: NSColor(white: 0.62, alpha: 1))
        let first = curves.first?.curve ?? Motion.edgeIn
        for (index, shot) in shots.enumerated() {
            let column = index % columns, row = index / columns
            let corner = CGPoint(
                x: margin + CGFloat(column) * (cell.width + gap), y: heading + CGFloat(row) * (cell.height + label + gap))
            let rect = CGRect(x: corner.x, y: size.height - corner.y - cell.height, width: cell.width, height: cell.height)
            context.cgContext.interpolationQuality = .high
            context.cgContext.draw(shot, in: rect)
            NSColor(white: 1, alpha: 0.12).setStroke()
            NSBezierPath(rect: rect.insetBy(dx: -0.5, dy: -0.5)).stroke()
            let time = times[index]
            let progress = Int((first.progress(at: time - origin) * 100).rounded())
            text(
                "\(Int(((time - start) * 1000).rounded())) ms", at: CGPoint(x: corner.x, y: corner.y + cell.height + 9),
                points: 22, weight: .semibold, colour: NSColor(white: 0.92, alpha: 1))
            text(
                "\(curves.first?.name ?? "") \(progress) %",
                at: CGPoint(x: corner.x + 120, y: corner.y + cell.height + 12), points: 18, weight: .regular,
                colour: NSColor(white: 0.55, alpha: 1))
        }
        return sheet.cgImage
    }

    // MARK: Desktop

    /// The desktop behind the HUD, as in the mockup, at 2×.
    private static func deskImage() -> CGImage? {
        let size = HUDScreen.sample.size
        let renderer = ImageRenderer(content: SnapshotDesk().frame(width: size.width, height: size.height))
        renderer.scale = 2
        return renderer.cgImage
    }

    /// The desktop as frosted glass of `glass`'s look sees it: blurred, its light dimmed and its colour raised.
    private static func frosted(_ desk: CGImage, glass: GlassLook) -> CGImage? {
        let recipe = glass.standIn
        let image = CIImage(cgImage: desk)
        let blurred = image.clampedToExtent()
            .applyingGaussianBlur(sigma: recipe.blur * 2)
            .cropped(to: image.extent)
        let light = CGFloat(recipe.light)
        let toned =
            blurred
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.5])
            .applyingFilter(
                "CIColorMatrix",
                parameters: [
                    "inputRVector": CIVector(x: light, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: light, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: light, w: 0),
                ])
        // Worked on the encoded values, not in linear light, as the mockup's CSS filters are.
        return CIContext(options: [.workingColorSpace: NSNull()]).createCGImage(toned, from: image.extent)
    }
}

/// The mockup's desktop: a bright wallpaper, a light document window, the menu bar with the notch, and the Dock.
private struct SnapshotDesk: View {
    private static let blobs: [(x: Double, y: Double, rx: Double, ry: Double, colour: UInt32)] = [
        (0.30, 0.20, 600, 500, 0x2BB5C9), (0.62, 0.78, 760, 620, 0xC2378F), (0.92, 0.18, 900, 700, 0x5960F2),
        (0.08, 0.92, 1100, 760, 0xFF7A3D),
    ]

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, size in
                let rect = CGRect(origin: .zero, size: size)
                context.fill(
                    Path(rect),
                    with: .linearGradient(
                        Gradient(stops: [
                            .init(color: Color(hex: 0x1B1F4B), location: 0), .init(color: Color(hex: 0x3A1A4F), location: 0.5),
                            .init(color: Color(hex: 0x12122A), location: 1),
                        ]), startPoint: CGPoint(x: size.width * 0.33, y: 0),
                        endPoint: CGPoint(x: size.width * 0.67, y: size.height)))
                for blob in Self.blobs {
                    var layer = context
                    layer.translateBy(x: size.width * blob.x, y: size.height * blob.y)
                    layer.scaleBy(x: 1, y: blob.ry / blob.rx)
                    let colour = Color(hex: blob.colour)
                    layer.fill(
                        Path(ellipseIn: CGRect(x: -blob.rx, y: -blob.rx, width: blob.rx * 2, height: blob.rx * 2)),
                        with: .radialGradient(
                            Gradient(stops: [
                                .init(color: colour, location: 0), .init(color: colour.opacity(0), location: 0.62),
                            ]), center: .zero, startRadius: 0, endRadius: blob.rx))
                }
            }
            window.offset(x: 250, y: 112)
            menuBar
            UnevenRoundedRectangle(bottomLeadingRadius: 11, bottomTrailingRadius: 11, style: .continuous)
                .fill(.black)
                .frame(width: 196, height: 33)
                .offset(x: 756 - 98)
            dock.offset(x: 756 - 320, y: 982 - 77)
        }
        .environment(\.colorScheme, .dark)
    }

    private var menuBar: some View {
        HStack(spacing: 22) {
            Text("Quillpad").font(.system(size: 13.5, weight: .semibold))
            ForEach(["File", "Edit", "View", "Window"], id: \.self) { Text($0).font(.system(size: 13.5, weight: .regular)) }
            Spacer()
            HStack(spacing: 18) {
                Text("Thu 17 Dec")
                Text("16:52")
            }
            .font(.system(size: 13.5, weight: .medium))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .frame(width: 1512, height: 37)
        .background(Color.black.opacity(0.18))
    }

    private var window: some View {
        let widths: [CGFloat] = [1, 0.94, 0.97, 0.62, 0, 1, 0.9, 0.96, 0.88, 0.4, 0, 0.98, 0.93, 0.97, 0.7, 0, 1, 0.86, 0.55]
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ForEach([0xFF5F57, 0xFEBC2E, 0x28C840] as [UInt32], id: \.self) { colour in
                    Circle().fill(Color(hex: colour)).frame(width: 12, height: 12)
                }
            }
            .padding(.horizontal, 18)
            .frame(width: 800, height: 52, alignment: .leading)
            .background(Color(hex: 0xF0F0EE))
            .overlay(alignment: .bottom) { Rectangle().fill(Color(hex: 0xE2E2DF)).frame(height: 1) }
            VStack(alignment: .leading, spacing: 0) {
                RoundedRectangle(cornerRadius: 4).fill(Color(hex: 0x2B2B30)).frame(width: 712 * 0.52, height: 22)
                    .padding(.bottom, 26)
                ForEach(Array(widths.enumerated()), id: \.offset) { _, width in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(hex: 0xC9C9CC))
                        .frame(width: 712 * width, height: width == 0 ? 0 : 11)
                        .padding(.bottom, width == 0 ? 14 : 14)
                }
            }
            .padding(.horizontal, 44)
            .padding(.vertical, 34)
            Spacer(minLength: 0)
        }
        .frame(width: 800, height: 770, alignment: .top)
        .background(Color(hex: 0xFBFBFA))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(hex: 0xFBFBFA))
                .shadow(color: .black.opacity(0.45), radius: 40, x: 0, y: 30)
        }
    }

    private var dock: some View {
        let apps: [(top: UInt32, bottom: UInt32, symbol: String, ink: Color)] = [
            (0x4FB2FF, 0x1D78F2, "envelope.fill", .white), (0x5FD0FF, 0x1E88E5, "safari", .white),
            (0xFFF7C2, 0xFFD54A, "note.text", Color(hex: 0x7A5A00)), (0xFF6B81, 0xE8344E, "music.note", .white),
            (0xFFFFFF, 0xE9E9EE, "calendar", Color(hex: 0xE8344E)), (0x6EE27A, 0x25B83A, "message.fill", .white),
            (0x7CC4FF, 0x3A8EE6, "folder.fill", .white), (0x3A3A40, 0x16161A, "terminal", .white),
        ]
        return HStack(spacing: 10) {
            ForEach(Array(apps.enumerated()), id: \.offset) { _, app in
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: app.top), Color(hex: app.bottom)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 52, height: 52)
                    .overlay {
                        Image(systemName: app.symbol).font(.system(size: 24, weight: .semibold)).foregroundStyle(app.ink)
                    }
                    .shadow(color: .black.opacity(0.25), radius: 3, x: 0, y: 2)
            }
        }
        .frame(width: 640, height: 70)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.white.opacity(0.16))
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.3), lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.25), radius: 15, x: 0, y: 10)
        }
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}
