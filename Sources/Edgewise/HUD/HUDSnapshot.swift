import AppKit
import CoreImage
import EdgewiseCore
import SwiftUI

/// Renders every state of the HUD to PNG files, off screen and with invented data: `Edgewise --snapshot-hud=<folder>`.
/// Nothing is put on screen. Each picture is a whole 1512 × 982 pt screen at 2×, with a desktop behind the HUD (a
/// wallpaper, a light window, the menu bar and the notch, the Dock) so the glass has something to show. The island's
/// main motions are also drawn as filmstrips (`filmstrip-*.png`): frames along the change, each with its time, from
/// the same timeline that drives the screen. The README's pictures come out as `hud-*.png`.
///
/// Liquid Glass is composited by the window server and cannot be drawn off screen, so snapshots draw a stand-in made
/// by hand (the desktop blurred and its colour raised, under the look's dark tint, with the same scrim, rim and shadow).
/// Snapshots only; on screen the HUD is the system's glass.
@MainActor enum HUDSnapshot {
    /// The timeline's clock in snapshots: updates are given in seconds after this.
    private static let base = 1000.0

    private typealias Step = (at: Double, update: HUDUpdate)

    /// The bottom of the sample screen around the island and the Dock, for filmstrips.
    private static let bottom = CGRect(x: 756 - 420, y: 982 - 300, width: 840, height: 300)
    /// A closer cut of the same for the README: the island and the Dock under it.
    private static let close = CGRect(x: 756 - 360, y: 982 - 236, width: 720, height: 236)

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
        /// A close-up of the island for the README, at 2×; `whole` keeps the whole screen at 1×.
        func readme(_ name: String, _ steps: [Step], at time: Double, whole: Bool = false) {
            guard let image = shot(frame(steps, at: time), desk: desk, look: look(.dock)) else { return }
            save(whole ? scaled(image, by: 0.5) : crop(image, close), name)
        }

        let visible = HUDScreen.sample.visible
        let fixtures = HUDFixtures.self

        // Volume.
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
            ], at: 1.07)

        // Brightness.
        still("brightness", [(0, .level(fixtures.brightness(0.55, nits: fixtures.nits(level: 0.55))))], at: 1)
        still("brightness-percent", [(0, .level(fixtures.brightness(0.55, nits: nil)))], at: 1)
        still("brightness-wall-stretch", [(0, .level(fixtures.brightness(1, nits: 500, stretch: 0.8)))], at: 1)
        let xdr: [Step] = [(0, .level(fixtures.brightness(1, nits: fixtures.nits(level: 1, boost: 0.64), boost: 0.64)))]
        still("brightness-xdr", xdr, at: 1)
        still(
            "brightness-xdr-ceiling",
            [(0, .level(fixtures.brightness(1, nits: 1000, boost: 0.82, ceiling: 1000)))], at: 1)
        still(
            "brightness-note", [(0, .level(fixtures.brightness(1, nits: 500, stretch: 0.7, note: "Battery low")))],
            at: 1)

        // The song card.
        let card: [Step] = [(0, .media(MediaHUD(item: fixtures.song, reason: .changed)))]
        still("card", card, at: 1.2)
        still("card-paused", [(0, .media(MediaHUD(item: paused(fixtures.song), reason: .paused)))], at: 1.2)
        still("card-no-cover", [(0, .media(MediaHUD(item: fixtures.bare, reason: .changed)))], at: 1.2)
        still("card-live-stream", [(0, .media(MediaHUD(item: fixtures.stream, reason: .changed)))], at: 1.2)
        still("card-long-title", [(0, .media(MediaHUD(item: fixtures.longSong, reason: .changed)))], at: 1.2)
        still("card-skip-count", skips([10, 20], start: 67), at: 0.8)
        still("card-skip-ghost", skips([10, 20], start: 67), at: 0.42)
        still("card-skip-back", skips([-10], start: 67), at: 0.9)
        let nextSong: [Step] = card + [(1.2, .media(MediaHUD(item: fixtures.nextSong, reason: .next, side: 1)))]
        still("card-next-slide", nextSong, at: 1.27)

        // Window placement: the little screen with the chosen window lit, the finger's light, and the outline on the
        // screen where the window lands. Each step: time, choice, and the finger (x right, y up, in dead zones).
        let start = fixtures.stripStart
        func placement(
            _ path: [(Double, Int, CGFloat, CGFloat)], layouts: [PlacementHUD.Layout] = fixtures.strip
        ) -> [Step] {
            path.enumerated().map { index, step in
                (
                    step.0,
                    .placement(
                        fixtures.placement(
                            layouts, selected: step.1, pointer: CGVector(dx: step.2, dy: step.3),
                            phase: index == 0 ? .armed : .scrubbing, visible: visible))
                )
            }
        }
        still("placement-fill", placement([(0, start, 0, 0)]), at: 1)
        still("placement-left-half", placement([(0, start, 0, 0), (0.3, 1, -1.6, 0.1)]), at: 1.2)
        still("placement-top-right", placement([(0, start, 0, 0), (0.3, 6, 1.4, 1.3)]), at: 1.2)
        still("placement-bottom-half", placement([(0, start, 0, 0), (0.3, 4, 0.1, -1.7)]), at: 1.2)
        still("placement-center", placement([(0, start, 0, 0)], layouts: fixtures.restoreStrip), at: 1)
        still("placement-bottom-left", placement([(0, start, 0, 0), (0.3, 7, -1.3, -1.3)]), at: 1.2)
        still(
            "placement-failure",
            [
                (0, .placement(
                    fixtures.placement(selected: start, phase: .armed, visible: visible, failure: "No window to place")))
            ], at: 1)

        // The switcher: sound outputs and apps.
        still(
            "scrub-outputs",
            [(0, .scrub(ScrubHUD(items: fixtures.outputs, selected: 1, lead: 0, phase: .scrubbing)))], at: 1)
        still("scrub-apps", [(0, .scrub(ScrubHUD(items: fixtures.apps, selected: 2, lead: 0.3, phase: .scrubbing)))], at: 1)

        // Toasts.
        still("toast", [(0, .toast(ActionToast(symbol: "rectangle.3.group", title: "Mission Control")))], at: 0.8)
        still(
            "toast-nothing-playing",
            [(0, .media(MediaHUD(item: nil, reason: .failed("Nothing is playing"))))], at: 0.8)
        still(
            "toast-failure",
            [
                (0, .toast(
                    ActionToast(symbol: "moon.fill", title: "Do Not Disturb", failure: "Needs Accessibility access")))
            ], at: 0.8)

        // One content morphing into another, half way.
        let morph: [Step] = [
            (0, .level(fixtures.volume(0.62, output: fixtures.airPods))),
            (1, .media(MediaHUD(item: fixtures.song, reason: .changed))),
        ]
        still("morph-volume-to-card", morph, at: 1.07)

        // The looks, the accessibility settings.
        still("look-smoke", card, at: 1.2, glass: .lens)
        still("look-light", card, at: 1.2, glass: .clear)
        still("look-smoke-brightness", xdr, at: 1, glass: .lens)
        still("look-light-brightness", xdr, at: 1, glass: .clear)
        still("reduce-transparency", card, at: 1.2) { $0.mode = .solid }
        still("increase-contrast", card, at: 1.2) { $0.contrast = true }
        still("reduce-motion-morph", morph, at: 1.07, calm: true)

        // The README's pictures.
        readme("hud-volume", [(0, .level(fixtures.volume(0.62, output: fixtures.airPods)))], at: 1)
        readme("hud-brightness-boost", xdr, at: 1)
        readme("hud-song-card", skips([10, 20], start: 67), at: 0.8)
        readme("hud-window-placement", placement([(0, start, 0, 0), (0.3, 6, 1.4, 1.3)]), at: 1.2, whole: true)

        // Filmstrips of the main motions.
        let ramp: [Step] = stride(from: 0.0, through: 0.42, by: 1.0 / 120).map { time in
            let share = min(time / 0.42, 1)
            let eased = share * share * (3 - 2 * share)
            return (time, .level(fixtures.volume(0.3 + 0.32 * eased, output: fixtures.airPods)))
        }
        save(
            filmstrip(
                "Enter: the island rises 10 pt above the Dock as it fades in from 96 %, the volume following the finger",
                curves: [("island in", Motion.islandIn)], steps: ramp, crop: bottom, desk: desk, look: look(.dock)),
            "filmstrip-enter")
        save(
            filmstrip(
                "Morph: volume to song card on one surface; the volume blurs away, the card comes into focus",
                curves: [("morph", Motion.islandMorph)], steps: morph, start: 1, crop: bottom, desk: desk,
                look: look(.dock)),
            "filmstrip-morph-volume-card")
        save(
            filmstrip(
                "Window placement: the card morphs into the little screen, the window glides from fill to the left half",
                curves: [("morph", Motion.islandMorph), ("outline", Motion.outline)],
                steps: card + placement([(0.6, start, 0, 0), (0.8, 1, -1.6, 0)]), start: 0.6,
                end: 0.8 + Motion.outline.arrivalTime, crop: CGRect(origin: .zero, size: HUDScreen.sample.size),
                desk: desk, look: look(.dock)),
            "filmstrip-placement")
        save(
            filmstrip(
                "Exit: the island fades and sinks 6 pt",
                curves: [("island out", Motion.islandOut)],
                steps: [(0, .level(fixtures.volume(0.62, output: fixtures.airPods))), (1, .hide(immediately: true))],
                start: 1, crop: bottom, desk: desk, look: look(.dock)),
            "filmstrip-exit")
        save(
            filmstrip(
                "Skip: the count pulses to +20 s as the line glides to the ghost mark",
                curves: [("glide", Motion.glide), ("bump", Motion.bump)], steps: skips([10, 20], start: 67, gap: 0.5),
                start: 0.5, crop: bottom, desk: desk, look: look(.dock)),
            "filmstrip-skip")
        save(
            filmstrip(
                "Next song: the content slides 8 pt the way the finger went as it crossfades",
                curves: [("morph", Motion.islandMorph)], steps: nextSong, start: 1.2, crop: bottom, desk: desk,
                look: look(.dock)),
            "filmstrip-next-song")
        let boost: [Step] =
            [(0, .level(fixtures.brightness(1, nits: 500)))]
            + stride(from: 0.1, through: 0.3, by: 1.0 / 60).map { time in
                (time, .level(fixtures.brightness(1, nits: 500, stretch: min((time - 0.1) / 0.2, 1))))
            }
            + [(0.31, .level(fixtures.brightness(1, nits: fixtures.nits(level: 1, boost: 0.12), boost: 0.12)))]
        save(
            filmstrip(
                "Brightness: pulled a few points past the wall, the XDR boost comes on in gold past the cap mark",
                curves: [("glide", Motion.glide)], steps: boost, start: 0.2, end: 0.31 + Motion.glide.arrivalTime,
                origin: 0.31, crop: bottom, desk: desk, look: look(.dock)),
            "filmstrip-boost")
        save(
            filmstrip(
                "Volume: the output changes from the speakers to AirPods",
                curves: [("glide", Motion.glide)],
                steps: [
                    (0, .level(fixtures.volume(0.48))),
                    (1, .level(fixtures.volume(0.48, output: fixtures.airPods))),
                ], start: 1, crop: bottom, desk: desk, look: look(.dock)),
            "filmstrip-output-swap")
        save(
            filmstrip(
                "Toast: the card morphs into a toast",
                curves: [("morph", Motion.islandMorph)],
                steps: card + [(1, .toast(ActionToast(symbol: "speaker.slash.fill", title: "Muted")))], start: 1,
                crop: bottom, desk: desk, look: look(.dock)),
            "filmstrip-toast")

        // The Settings Preview sequence, through the same timeline, at one moment of each content.
        let preview: [Step] = HUDPreview.script(now: HUDFixtures.reported, visible: visible)
        for (name, time) in [
            ("volume", 1.4), ("brightness-boost", 3.6), ("card-skip", 5.9), ("toast", 9.0), ("switcher", 10.1),
            ("placement", 11.2), ("restore", 12.35),
        ] {
            still("preview-\(name)", preview, at: time)
        }
        print(bounds(preview))
        return written
    }

    /// How far the island travels over the whole preview, sampled at 240 Hz: its rise and sink, its scale, and how much
    /// its size changes from one sample to the next.
    private static func bounds(_ steps: [Step]) -> String {
        var timeline = HUDTimeline()
        var index = 0
        var lift: CGFloat = 0
        var scale: CGFloat = 1
        var morph: CGFloat = 0
        var last: CGSize?
        for tick in 0...Int(13.5 * 240) {
            let time = Double(tick) / 240
            while index < steps.count, steps[index].at <= time {
                timeline.apply(
                    steps[index].update, at: base + steps[index].at,
                    date: HUDFixtures.reported.addingTimeInterval(steps[index].at))
                index += 1
            }
            timeline.advance(to: base + time)
            guard let island = timeline.frame(at: base + time).island else {
                last = nil
                continue
            }
            lift = max(lift, abs(island.lift))
            scale = min(scale, island.scale)
            if let last {
                morph = max(morph, abs(island.size.width - last.width), abs(island.size.height - last.height))
            }
            last = island.size
        }
        let points = { (value: CGFloat) in Double(value).formatted(.number.precision(.fractionLength(1))) }
        return "island over the preview: rises or sinks at most \(points(lift)) pt, scales down to "
            + "\(Double(scale).formatted(.number.precision(.fractionLength(3)))), "
            + "changes size at most \(points(morph)) pt in 1/240 s"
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
        let first = curves.first?.curve ?? Motion.islandIn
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

    /// The desktop as the glass of `glass`'s look sees it: blurred enough that shapes go soft but stay, its colour
    /// raised a little and its light kept nearly whole. The look's tint and the scrim go over it as the stand-in draws.
    private static func frosted(_ desk: CGImage, glass: GlassLook) -> CGImage? {
        let recipe = glass.standIn
        let image = CIImage(cgImage: desk)
        let blurred = image.clampedToExtent()
            .applyingGaussianBlur(sigma: recipe.blur * 2)
            .cropped(to: image.extent)
        let light = CGFloat(recipe.light)
        let toned =
            blurred
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: recipe.saturation])
            .applyingFilter(
                "CIColorMatrix",
                parameters: [
                    "inputRVector": CIVector(x: light, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: light, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: light, w: 0),
                ])
        // Worked on the encoded values, not in linear light, as CSS filters are.
        return CIContext(options: [.workingColorSpace: NSNull()]).createCGImage(toned, from: image.extent)
    }

    /// `image` (a whole screen at 2×) cut to `rect`, in points.
    private static func crop(_ image: CGImage, _ rect: CGRect) -> CGImage? {
        image.cropping(to: CGRect(x: rect.minX * 2, y: rect.minY * 2, width: rect.width * 2, height: rect.height * 2))
    }

    /// `image` drawn at `factor` of its size.
    private static func scaled(_ image: CGImage, by factor: CGFloat) -> CGImage? {
        let width = Int(CGFloat(image.width) * factor)
        let height = Int(CGFloat(image.height) * factor)
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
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
