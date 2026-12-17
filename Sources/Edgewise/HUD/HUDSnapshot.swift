import AppKit
import CoreImage
import ImageIO
import EdgewiseCore
import UniformTypeIdentifiers

/// `Edgewise --snapshot-hud=<folder>`: every face of the island and the key frames of its transitions, drawn off screen
/// to PNG with invented songs and covers drawn here. Nothing goes on screen. Glass cannot draw off screen, so the
/// plate is a dark stand-in over a blurred copy of the backdrop: a snapshot shows the drawing, not how real glass
/// bends what lies under it. The backdrop is half a dark desktop and half a light page, since the island has to
/// read on both.
@MainActor enum HUDSnapshot {
    static func render(to folder: URL) {
        _ = NSApplication.shared
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            print("snapshot-hud: cannot make \(folder.path): \(error.localizedDescription)")
            return
        }
        let studio = SnapshotStudio(folder: folder)
        studio.shootAll()
        studio.benchmark()
        print("snapshot-hud: \(studio.written.count) images in \(folder.path)")
    }
}

@MainActor private final class SnapshotStudio {
    let folder: URL
    let scale: CGFloat = 2
    let backdrop: CGImage?
    let blurred: CGImage?
    private(set) var written: [String] = []
    /// The moment every scene starts at, and the wall clock then.
    let start = 1000.0
    let startDate = Date(timeIntervalSinceReferenceDate: 800_000_000)

    init(folder: URL) {
        self.folder = folder
        backdrop = Samples.backdrop(scale: scale)
        blurred = backdrop.flatMap { Samples.blur($0, radius: GlassRecipe.blurRadius * 2) }
    }

    // MARK: Scenes

    func scene(calm: Bool = false, _ change: (inout AppearanceSettings) -> Void = { _ in }) -> HUDScene {
        var appearance = AppearanceSettings()
        change(&appearance)
        var scene = HUDScene()
        scene.calm = calm
        scene.configure(appearance, at: start)
        return scene
    }

    func send(_ update: HUDUpdate, to scene: inout HUDScene, at moment: Double) {
        scene.apply(update, at: moment, date: startDate.addingTimeInterval(moment - start))
    }

    /// Plays the scene on at 120 frames a second up to `moment`, as the display link would.
    func play(_ scene: inout HUDScene, to moment: Double) {
        var now = scene.time
        while now < moment {
            now = min(now + 1.0 / 120, moment)
            scene.advance(to: now)
        }
    }

    func shot(_ scene: HUDScene, _ name: String, solid: Bool = false) {
        let size = PanelLayout.size
        let width = Int(size.width * scale)
        let height = Int(size.height * scale)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return }
        if let backdrop { context.draw(backdrop, in: CGRect(x: 0, y: 0, width: width, height: height)) }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        let painter = HUDPainter(
            scene: scene, surface: solid ? .solid : .standIn(backdrop: blurred),
            recipe: .of(scene.appearance.glass), scale: scale)
        painter.draw(in: context)
        guard let image = context.makeImage() else { return }
        let url = folder.appendingPathComponent(name + ".png")
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(destination, image, nil)
        if CGImageDestinationFinalize(destination) { written.append(name) }
    }

    func shootAll() {
        levels()
        cards()
        cardMotion()
        scrubs()
        toasts()
        accessibility()
    }

    private func level(_ change: (inout LevelHUD) -> Void) -> LevelHUD {
        var hud = LevelHUD(action: .volume, level: 0.62)
        change(&hud)
        return hud
    }

    private func levels() {
        let t = start
        var s = scene()
        send(.level(level { _ in }), to: &s, at: t)
        play(&s, to: t + 0.6)
        shot(s, "level-volume")

        s = scene()
        send(.level(level { $0.phase = .peek }), to: &s, at: t)
        play(&s, to: t + 0.6)
        shot(s, "level-volume-peek")

        s = scene()
        send(.level(level { $0.muted = true }), to: &s, at: t)
        play(&s, to: t + 0.6)
        shot(s, "level-volume-muted")

        // Pushed past the top: the plate stretches to the right and thins, the light runs past the mark.
        s = scene()
        send(.level(level { $0.level = 1 }), to: &s, at: t)
        send(.level(level { $0.level = 1; $0.stretch = 0.8 }), to: &s, at: t + 0.3)
        play(&s, to: t + 0.7)
        shot(s, "level-volume-stretch")

        // Headphones held at their limit: the mark at 70, the output's name above the bar.
        s = scene()
        send(.level(level { $0.level = 0.7; $0.cap = 0.7; $0.device = "AirPods Pro" }), to: &s, at: t)
        send(.level(level { $0.level = 0.7; $0.cap = 0.7; $0.stretch = 0.5; $0.device = "AirPods Pro" }), to: &s,
            at: t + 0.3)
        play(&s, to: t + 0.8)
        shot(s, "level-headphone-cap")

        func bright(_ change: (inout LevelHUD) -> Void) -> LevelHUD {
            var hud = LevelHUD(action: .brightness, level: 0.55, nits: 420)
            change(&hud)
            return hud
        }
        s = scene()
        send(.level(bright { _ in }), to: &s, at: t)
        play(&s, to: t + 0.6)
        shot(s, "level-brightness-nits")

        s = scene()
        send(.level(bright { $0.nits = nil; $0.level = 0.64 }), to: &s, at: t)
        play(&s, to: t + 0.6)
        shot(s, "level-brightness-percent")

        // At the wall with the boost refused: the reason in the caption line.
        s = scene()
        send(.level(bright { $0.level = 1; $0.nits = 500 }), to: &s, at: t)
        send(.level(bright { $0.level = 1; $0.nits = 500; $0.stretch = 0.65; $0.note = "Battery low" }), to: &s,
            at: t + 0.3)
        play(&s, to: t + 0.9)
        shot(s, "level-brightness-note")

        // The boost breaking through: the snap with its overshoot and flash, then the boost range.
        s = scene()
        send(.level(bright { $0.level = 1; $0.nits = 500 }), to: &s, at: t)
        send(.level(bright { $0.level = 1; $0.nits = 500; $0.stretch = 1 }), to: &s, at: t + 0.2)
        send(.level(bright { $0.level = 1; $0.nits = 550; $0.boost = 0.04 }), to: &s, at: t + 0.4)
        play(&s, to: t + 0.49)
        shot(s, "level-boost-snap")
        send(.level(bright { $0.level = 1; $0.nits = 1100; $0.boost = 0.55 }), to: &s, at: t + 0.6)
        play(&s, to: t + 1.4)
        shot(s, "level-boost")

        // The panel can show no more right now: the reading stops at the ceiling with a warm stop.
        s = scene()
        send(.level(bright { $0.level = 1; $0.nits = 1100; $0.boost = 0.7; $0.ceiling = 1030 }), to: &s, at: t)
        play(&s, to: t + 2.5)
        shot(s, "level-boost-ceiling")

        s = scene()
        send(.level(level { $0.available = false }), to: &s, at: t)
        play(&s, to: t + 0.6)
        shot(s, "level-unavailable")
    }

    private func media(_ index: Int, reason: MediaHUD.Reason = .changed, playing: Bool = true, art: Bool = true,
        elapsed: Double = 67, side: Double? = nil, target: Double? = nil) -> MediaHUD
    {
        MediaHUD(
            item: Samples.song(index, playing: playing, art: art, elapsed: elapsed, at: startDate), reason: reason,
            side: side, targetPosition: target)
    }

    private func cards() {
        let t = start
        var s = scene()
        send(.media(media(0)), to: &s, at: t)
        play(&s, to: t + 0.8)
        shot(s, "card")

        // Paused: the triangle has folded into the bars over the dimmed cover.
        s = scene()
        send(.media(media(0)), to: &s, at: t)
        send(.media(media(0, reason: .paused, playing: false)), to: &s, at: t + 0.8)
        play(&s, to: t + 0.875)
        shot(s, "card-pause-morph")
        play(&s, to: t + 1.6)
        shot(s, "card-paused")

        // Two skip taps: the chip springs on each and shows the running total; the line glides to where it lands.
        s = scene()
        send(.media(media(1, reason: .skipped(total: 10), target: 77)), to: &s, at: t)
        send(.media(media(1, reason: .skipped(total: 20), target: 87)), to: &s, at: t + 0.5)
        play(&s, to: t + 0.56)
        shot(s, "card-skip-pulse")
        play(&s, to: t + 1.2)
        shot(s, "card-skip-chip")
        send(.media(media(1, reason: .skipped(total: -10), target: 57)), to: &s, at: t + 1.3)
        play(&s, to: t + 1.9)
        shot(s, "card-skip-back")

        // A command that did not go through: the card shakes its head, the reason in place of the artist.
        s = scene()
        send(.media(media(0)), to: &s, at: t)
        send(.media(media(0, reason: .failed("This player can\u{2019}t skip"))), to: &s, at: t + 0.8)
        play(&s, to: t + 0.835)
        shot(s, "card-failure-shake")
        play(&s, to: t + 1.6)
        shot(s, "card-failure")

        // No cover: the playing app's own colour and icon.
        s = scene()
        send(.media(media(3, art: false)), to: &s, at: t)
        play(&s, to: t + 0.8)
        shot(s, "card-placeholder")

        // A title too long for its room fades out at its end; a live stream has no progress line.
        s = scene()
        send(.media(media(2)), to: &s, at: t)
        play(&s, to: t + 0.8)
        shot(s, "card-long-title")

        // Nothing playing: no card, a toast in the caution colour.
        s = scene()
        send(.media(MediaHUD(item: nil, reason: .failed("Nothing is playing"))), to: &s, at: t)
        play(&s, to: t + 0.6)
        shot(s, "media-nothing-playing")
    }

    private func cardMotion() {
        let t = start
        // Coming up on its own: the glass, the cover 50 ms after, the words 80 ms after rising 7 points.
        var s = scene()
        send(.media(media(0)), to: &s, at: t)
        for (index, ms) in [8, 40, 70, 110, 170, 300].enumerated() {
            play(&s, to: t + Double(ms) / 1000)
            shot(s, "card-enter-\(index + 1)-\(ms)ms")
        }
        // Going when its time is up: the words lift and dissolve, the cover after them, the glass 120 ms after.
        let leave = t + HUDTiming.cardHold
        for (index, ms) in [20, 60, 110, 170, 260].enumerated() {
            play(&s, to: leave + Double(ms) / 1000)
            shot(s, "card-leave-\(index + 1)-\(ms)ms")
        }

        // Flicked to the next song: the old cover and words go right, the new ones come from the left.
        s = scene()
        send(.media(media(0)), to: &s, at: t)
        send(.media(media(1, reason: .next, elapsed: 0, side: 1)), to: &s, at: t + 1)
        for (index, ms) in [40, 80, 140].enumerated() {
            play(&s, to: t + 1 + Double(ms) / 1000)
            shot(s, "card-swap-\(index + 1)-\(ms)ms")
        }

        // The level lingering after a slide turns into the card when the song changes.
        s = scene()
        send(.level(level { $0.level = 0.4 }), to: &s, at: t)
        send(.hide(immediately: false), to: &s, at: t + 0.3)
        send(.media(media(1, reason: .next, side: 1)), to: &s, at: t + 0.5)
        play(&s, to: t + 0.6)
        shot(s, "morph-level-to-card-100ms")
        play(&s, to: t + 0.72)
        shot(s, "morph-level-to-card-220ms")

        // A song that changes in the middle of a slide waits; once the level has let go, the card comes up for the
        // time it has left.
        s = scene()
        send(.level(level { $0.level = 0.5 }), to: &s, at: t)
        send(.media(media(1, reason: .next, side: 1)), to: &s, at: t + 0.2)
        send(.level(level { $0.level = 0.52 }), to: &s, at: t + 0.4)
        play(&s, to: t + 0.45)
        shot(s, "card-waits-during-slide")
        send(.hide(immediately: false), to: &s, at: t + 0.5)
        play(&s, to: t + 0.5 + AppearanceSettings().hideDelay + 0.5)
        shot(s, "card-after-slide")
    }

    private func scrubs() {
        let t = start
        let apps = Samples.apps.map { ScrubHUD.Item(id: $0.id, title: $0.title, isApp: true) }
        var s = scene()
        send(.scrub(ScrubHUD(items: Array(apps.prefix(7)), selected: 0, lead: 0, phase: .armed)), to: &s, at: t)
        play(&s, to: t + 0.12)
        shot(s, "scrub-armed")
        send(.scrub(ScrubHUD(items: Array(apps.prefix(7)), selected: 2, lead: 0.6, phase: .scrubbing)), to: &s,
            at: t + 0.4)
        play(&s, to: t + 0.9)
        shot(s, "scrub-lead")
        send(.scrub(ScrubHUD(items: Array(apps.prefix(7)), selected: 3, lead: 0, phase: .committed)), to: &s,
            at: t + 1)
        play(&s, to: t + 1.06)
        shot(s, "scrub-committed-pop")

        s = scene()
        send(.scrub(ScrubHUD(items: apps, selected: 9, lead: -0.3, phase: .scrubbing)), to: &s, at: t)
        play(&s, to: t + 0.6)
        shot(s, "scrub-overflow")

        s = scene()
        let tabs = Samples.tabs.enumerated().map { ScrubHUD.Item(id: "tab-\($0.offset)", title: $0.element, isApp: false) }
        send(.scrub(ScrubHUD(items: tabs, selected: 1, lead: 0.2, phase: .scrubbing)), to: &s, at: t)
        play(&s, to: t + 0.6)
        shot(s, "scrub-tabs")
        send(.scrub(ScrubHUD(items: tabs, selected: 1, lead: 0, phase: .cancelled)), to: &s, at: t + 0.7)
        play(&s, to: t + 0.75)
        shot(s, "scrub-cancelled")
    }

    private func toasts() {
        let t = start
        var s = scene()
        send(.toast(ActionToast(symbol: "rectangle.3.group", title: "Mission Control")), to: &s, at: t)
        play(&s, to: t + 0.6)
        shot(s, "toast")

        s = scene()
        send(.toast(ActionToast(symbol: "speaker.slash.fill", title: "Mute", failure: "No output can be muted")),
            to: &s, at: t)
        play(&s, to: t + 0.6)
        shot(s, "toast-failure")
    }

    private func accessibility() {
        let t = start
        // Reduce Motion: the card's parts come together with the glass, nothing travels.
        var s = scene(calm: true)
        send(.media(media(0)), to: &s, at: t)
        play(&s, to: t + 0.07)
        shot(s, "reduce-motion-card-enter-70ms")

        // Reduce Transparency: an opaque plate.
        s = scene()
        send(.level(level { _ in }), to: &s, at: t)
        play(&s, to: t + 0.6)
        shot(s, "reduce-transparency-level", solid: true)

        // In the middle of the screen.
        s = scene { $0.position = .centre }
        send(.media(media(1)), to: &s, at: t)
        play(&s, to: t + 0.8)
        shot(s, "card-centre-position")
    }

    // MARK: Cost

    /// Times the drawing the screen does over the glass, frame by frame at 2x: a slide and a change of song.
    func benchmark() {
        let size = PanelLayout.size
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return }
        context.translateBy(x: 0, y: size.height * scale)
        context.scaleBy(x: scale, y: -scale)
        func measure(_ name: String, frames: Int, _ step: (inout HUDScene, Double) -> Void) {
            var s = scene()
            var total = 0.0
            var worst = 0.0
            for frame in 0..<frames {
                let now = start + Double(frame) / 120
                step(&s, now)
                s.advance(to: now)
                let begin = CACurrentMediaTime()
                context.clear(CGRect(origin: .zero, size: size))
                HUDPainter(scene: s, surface: .glass, recipe: .of(.dock), scale: scale).draw(in: context)
                let spent = CACurrentMediaTime() - begin
                total += spent
                worst = max(worst, spent)
            }
            let mean = total / Double(frames) * 1000
            print(String(format: "snapshot-hud: %@ draws in %.2f ms a frame on average, %.2f ms at worst",
                name, mean, worst * 1000))
        }
        measure("a level slide", frames: 240) { s, now in
            let level = 0.2 + 0.6 * (now - start) / 2
            send(.level(LevelHUD(action: .volume, level: level)), to: &s, at: now)
        }
        measure("a change of song", frames: 240) { s, now in
            if now == start { send(.media(media(0)), to: &s, at: now) }
            if abs(now - (start + 0.5)) < 0.001 { send(.media(media(1, reason: .next, side: 1)), to: &s, at: now) }
        }
    }
}

// MARK: - Samples

/// Invented songs, apps and covers. No real title, artist or cover; the apps are ones every Mac has.
@MainActor private enum Samples {
    static let songs: [(title: String, artist: String, album: String, duration: Double?, app: String)] = [
        ("Glasshouse Weather", "The Quiet Arcades", "Northern Static", 214, "com.apple.Music"),
        ("Saltlight", "Ines Varga & Tomo Reyes", "Low Tide Radio", 247, "com.apple.Music"),
        ("An Unreasonably Long Song Title That Will Not Fit (Extended Night Version)",
         "Somebody With A Very Long Stage Name feat. Another One", "Live From Nowhere", nil, "com.apple.Safari"),
        ("Episode 41: Small Machines", "The Workbench Hour", "Season Three", 2780, "com.apple.podcasts"),
    ]

    static let apps: [(id: String, title: String)] = [
        ("com.apple.finder", "Finder"), ("com.apple.Safari", "Safari"), ("com.apple.mail", "Mail"),
        ("com.apple.Notes", "Notes"), ("com.apple.Music", "Music"), ("com.apple.iCal", "Calendar"),
        ("com.apple.MobileSMS", "Messages"), ("com.apple.Photos", "Photos"), ("com.apple.Terminal", "Terminal"),
        ("com.apple.Preview", "Preview"), ("com.apple.systempreferences", "System Settings"),
        ("com.apple.TextEdit", "TextEdit"), ("com.apple.Maps", "Maps"), ("com.apple.reminders", "Reminders"),
    ]

    static let tabs = ["Project notes", "Weather radar", "Recipe: lentil soup", "Release checklist", "Map of the bay"]

    static func song(_ index: Int, playing: Bool, art: Bool, elapsed: Double, at date: Date) -> NowPlaying {
        let song = songs[index % songs.count]
        let cover = art ? covers[index % 3] : nil
        return NowPlaying(
            bundleID: song.app, title: song.title, artist: song.artist, album: song.album, duration: song.duration,
            elapsed: song.duration == nil ? nil : elapsed, timestamp: date, rate: playing ? 1 : 0, artwork: cover,
            artworkID: cover == nil ? nil : "sample-cover-\(index % 3)")
    }

    /// Three covers, drawn here: a sun over water, rings of warm light, and stripes.
    static let covers: [Data] = (0..<3).compactMap { cover($0) }

    private static func cover(_ index: Int) -> Data? {
        let side = 600
        let size = CGFloat(side)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        func colour(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
            CGColor(srgbRed: r, green: g, blue: b, alpha: a)
        }
        func gradient(_ colours: [CGColor], _ from: CGPoint, _ to: CGPoint) {
            guard let made = CGGradient(colorsSpace: space, colors: colours as CFArray, locations: nil) else { return }
            context.drawLinearGradient(made, start: from, end: to, options: [])
        }
        switch index {
        case 0:
            gradient([colour(0.05, 0.12, 0.3), colour(0.16, 0.42, 0.62), colour(0.95, 0.62, 0.45)],
                CGPoint(x: 0, y: size), CGPoint(x: 0, y: size * 0.38))
            context.setFillColor(colour(0.04, 0.1, 0.22))
            context.fill(CGRect(x: 0, y: 0, width: size, height: size * 0.38))
            context.setFillColor(colour(1, 0.84, 0.62))
            context.fillEllipse(in: CGRect(x: size * 0.34, y: size * 0.3, width: size * 0.32, height: size * 0.32))
            context.setFillColor(colour(0.04, 0.1, 0.22))
            context.fill(CGRect(x: 0, y: 0, width: size, height: size * 0.38))
            for row in 0..<7 {
                let y = size * (0.34 - Double(row) * 0.045)
                let width = size * (0.3 - Double(row) * 0.035)
                context.setFillColor(colour(1, 0.8, 0.6, 0.75 - Double(row) * 0.09))
                context.fill(CGRect(x: size / 2 - width / 2, y: y, width: width, height: size * 0.012))
            }
        case 1:
            gradient([colour(0.98, 0.42, 0.24), colour(0.62, 0.1, 0.42)], CGPoint(x: 0, y: size),
                CGPoint(x: size, y: 0))
            for ring in (1...6).reversed() {
                let radius = size * 0.08 * CGFloat(ring)
                context.setStrokeColor(colour(1, 0.9, 0.7, 0.16 + 0.05 * Double(6 - ring)))
                context.setLineWidth(size * 0.02)
                context.strokeEllipse(in: CGRect(x: size * 0.62 - radius, y: size * 0.38 - radius, width: radius * 2,
                    height: radius * 2))
            }
            context.setFillColor(colour(1, 0.95, 0.85))
            context.fill(CGRect(x: size * 0.1, y: size * 0.84, width: size * 0.42, height: size * 0.035))
        default:
            gradient([colour(0.12, 0.3, 0.2), colour(0.05, 0.12, 0.1)], CGPoint(x: 0, y: size), CGPoint(x: 0, y: 0))
            for stripe in 0..<9 {
                let x = size * (-0.2 + Double(stripe) * 0.16)
                context.saveGState()
                context.translateBy(x: x, y: 0)
                context.rotate(by: 0.5)
                context.setFillColor(stripe % 3 == 0 ? colour(0.95, 0.85, 0.3, 0.9) : colour(0.4, 0.75, 0.5, 0.5))
                context.fill(CGRect(x: 0, y: -size, width: size * 0.06, height: size * 3))
                context.restoreGState()
            }
        }
        guard let image = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.88])
    }

    /// The desktop the island floats over: a dusk wallpaper on the left, a light page on the right.
    static func backdrop(scale: CGFloat) -> CGImage? {
        let size = PanelLayout.size
        let width = Int(size.width * scale)
        let height = Int(size.height * scale)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        func colour(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
            CGColor(srgbRed: r, green: g, blue: b, alpha: a)
        }
        if let wallpaper = CGGradient(
            colorsSpace: space,
            colors: [colour(0.1, 0.12, 0.3), colour(0.36, 0.2, 0.46), colour(0.86, 0.46, 0.36)] as CFArray,
            locations: [0, 0.55, 1])
        {
            context.drawLinearGradient(
                wallpaper, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: size.width * 0.7, y: 0),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        for (x, y, r, c) in [(90.0, 40.0, 70.0, colour(1, 0.7, 0.4, 0.35)), (200, 130, 60, colour(0.4, 0.6, 1, 0.3))] {
            if let blob = CGGradient(colorsSpace: space, colors: [c, colour(1, 1, 1, 0)] as CFArray, locations: nil) {
                context.drawRadialGradient(
                    blob, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: r,
                    options: [])
            }
        }
        // A light window: title bar, a heading and lines of text.
        let page = CGRect(x: size.width * 0.56, y: -20, width: size.width * 0.5, height: size.height + 8)
        context.setShadow(offset: CGSize(width: 0, height: -4), blur: 18, color: colour(0, 0, 0, 0.35))
        context.setFillColor(colour(0.98, 0.98, 0.97))
        context.addPath(CGPath(roundedRect: page, cornerWidth: 12, cornerHeight: 12, transform: nil))
        context.fillPath()
        context.setShadow(offset: .zero, blur: 0, color: nil)
        context.setFillColor(colour(0.92, 0.92, 0.91))
        context.fill(CGRect(x: page.minX, y: page.maxY - 30, width: page.width, height: 22))
        for (index, dot) in [colour(1, 0.37, 0.34), colour(1, 0.74, 0.2), colour(0.18, 0.78, 0.3)].enumerated() {
            context.setFillColor(dot)
            context.fillEllipse(in: CGRect(x: page.minX + 12 + CGFloat(index) * 16, y: page.maxY - 24, width: 10,
                height: 10))
        }
        context.setFillColor(colour(0.2, 0.2, 0.22))
        context.fill(CGRect(x: page.minX + 18, y: page.maxY - 52, width: 150, height: 9))
        var y = page.maxY - 70
        while y > 0 {
            context.setFillColor(colour(0.45, 0.45, 0.47, 0.55))
            context.fill(CGRect(x: page.minX + 18, y: y, width: page.width - 60 - (y.truncatingRemainder(dividingBy: 3)) * 20,
                height: 4.5))
            y -= 11
        }
        return context.makeImage()
    }

    static func blur(_ image: CGImage, radius: Double) -> CGImage? {
        let source = CIImage(cgImage: image)
        let blurred = source.clampedToExtent().applyingGaussianBlur(sigma: radius / 2).cropped(to: source.extent)
        return CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any])
            .createCGImage(blurred, from: source.extent)
    }
}
