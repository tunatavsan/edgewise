import AppKit
import EdgewiseCore
import ImageIO
import UniformTypeIdentifiers

/// Invented data for the HUD's snapshots and the Preview button in Settings: songs, covers, outputs and apps that do
/// not exist.
enum HUDFixtures {
    static let speakers = (name: "MacBook Pro Speakers", kind: OutputKind.speakers)
    static let airPods = (name: "AirPods Pro", kind: OutputKind.airPods)
    static let headphones = (name: "Studio Headphones", kind: OutputKind.headphones)
    static let display = (name: "Desk Display", kind: OutputKind.display)

    /// The moment the songs' positions were last reported.
    static let reported = Date(timeIntervalSinceReferenceDate: 800_000_000)

    static func volume(
        _ level: Double, output: (name: String, kind: OutputKind) = speakers, muted: Bool = false,
        phase: LevelHUD.Phase = .adjusting, stretch: Double = 0, cap: Double? = nil, available: Bool = true
    ) -> LevelHUD {
        LevelHUD(
            action: .volume, level: level, muted: muted, available: available, phase: phase, stretch: stretch, cap: cap,
            device: output.name, deviceKind: output.kind)
    }

    static func brightness(
        _ level: Double, nits: Double?, stretch: Double = 0, boost: Double? = nil, ceiling: Double? = nil,
        note: String? = nil
    ) -> LevelHUD {
        LevelHUD(
            action: .brightness, level: level, nits: nits, stretch: stretch, boost: boost, ceiling: ceiling, note: note)
    }

    /// Nits for a brightness level on an invented panel: 500 at the system's cap, 1600 at the boost's peak.
    static func nits(level: Double, boost: Double? = nil) -> Double {
        if let boost { return ((500 + 1100 * boost) / 50).rounded() * 50 }
        let nits = 4 + 496 * level * level
        return nits > 100 ? (nits / 50).rounded() * 50 : (nits / 10).rounded() * 10
    }

    // MARK: Songs

    static var song: NowPlaying {
        NowPlaying(
            bundleID: "com.apple.Music", title: "Glasshouse Weather", artist: "The Quiet Arcades", album: "Low Tide Radio",
            duration: 214, elapsed: 67, timestamp: reported, rate: 1, artwork: sunsetCover, artworkID: "fixture-sunset")
    }

    static var nextSong: NowPlaying {
        NowPlaying(
            bundleID: "com.apple.Music", title: "Paper Satellites", artist: "Mona Vale", album: "Orbit Songs",
            duration: 187, elapsed: 0, timestamp: reported, rate: 1, artwork: orbitCover, artworkID: "fixture-orbit")
    }

    static var longSong: NowPlaying {
        NowPlaying(
            bundleID: "com.apple.Music",
            title: "A Very Long Song Title That Goes On Past the Card's Edge (Extended Night Mix)",
            artist: "The Quiet Arcades featuring the Harbour Lights Choir", album: "Low Tide Radio", duration: 3725,
            elapsed: 1810, timestamp: reported, rate: 1, artwork: orbitCover, artworkID: "fixture-orbit")
    }

    static var stream: NowPlaying {
        NowPlaying(
            bundleID: "com.apple.Music", title: "Night Drive Radio", artist: "Live", rate: 1, artwork: nil, artworkID: nil)
    }

    static var bare: NowPlaying {
        NowPlaying(
            bundleID: "com.apple.Music", title: "Untitled Demo 4", artist: "Mona Vale", duration: 158, elapsed: 41,
            timestamp: reported, rate: 1)
    }

    // MARK: Top edge

    /// The choices the engine offers, in its order (`PlacementPad.Choice`): the middle (fill for a window that does
    /// not fill the screen), then the halves and the quarters. The finger begins on the middle.
    static let strip: [PlacementHUD.Layout] = PlacementPad.Choice.allCases.map { choice in
        choice.layout.flatMap { PlacementHUD.Layout(rawValue: $0.rawValue) } ?? .fill
    }
    static let stripStart = 0
    /// The same choices for a window that already fills the screen: the middle centres it.
    static let restoreStrip: [PlacementHUD.Layout] = [.center] + strip.dropFirst()

    /// Window placement over `visible` (a screen's visible frame): `layouts` along the strip, each target where the
    /// engine's geometry puts a window of an invented size there; restore goes back to an invented earlier frame.
    static func placement(
        _ layouts: [PlacementHUD.Layout] = strip, selected: Int, lead: Double = 0, pointer: CGVector = .zero,
        phase: ScrubHUD.Phase = .scrubbing, visible: CGRect, failure: String? = nil
    ) -> PlacementHUD {
        let targets = layouts.map { layout in
            guard layout != .restore, let window = WindowLayout(rawValue: layout.rawValue) else {
                return CGRect(
                    x: visible.minX + visible.width * 0.18, y: visible.minY + visible.height * 0.2,
                    width: visible.width * 0.46, height: visible.height * 0.58
                ).integral
            }
            return PlacementGeometry.target(for: window, in: visible, gap: 8, window: CGSize(width: 900, height: 640))
        }
        return PlacementHUD(
            layouts: layouts, selected: selected, lead: lead, pointer: pointer, phase: phase,
            targets: failure == nil ? targets : [], screen: visible, appName: failure == nil ? "Quillpad" : nil,
            failure: failure)
    }

    static let outputs = [
        ScrubHUD.Item(id: "out-1", title: "MacBook Pro Speakers", isApp: false, symbol: "laptopcomputer"),
        ScrubHUD.Item(id: "out-2", title: "AirPods Pro", isApp: false, symbol: "airpodspro"),
        ScrubHUD.Item(id: "out-3", title: "Desk Display", isApp: false, symbol: "display"),
        ScrubHUD.Item(id: "out-4", title: "Kitchen Speaker", isApp: false, symbol: "hifispeaker.fill"),
    ]

    static let apps = [
        ScrubHUD.Item(id: "com.example.quillpad", title: "Quillpad", isApp: true),
        ScrubHUD.Item(id: "com.example.tidewatch", title: "Tidewatch", isApp: true),
        ScrubHUD.Item(id: "com.example.lanternmail", title: "Lantern Mail", isApp: true),
        ScrubHUD.Item(id: "com.example.boxkite", title: "Boxkite", isApp: true),
        ScrubHUD.Item(id: "com.example.northdeck", title: "Northdeck", isApp: true),
    ]

    // MARK: Covers

    /// A sunset over the sea: the mockup's cover.
    static let sunsetCover: Data? = png(side: 240) { context, side in
        let unit = side / 80
        let colours: [(CGFloat, UInt32)] = [(0, 0x0E2A5C), (0.34, 0x2E5A8F), (0.58, 0xF19A6B), (0.6, 0x0B1B3A), (1, 0x08142C)]
        let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colours.map { rgb($0.1) } as CFArray,
            locations: colours.map(\.0))!
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: side), end: .zero, options: [])
        // The sun, with its glow.
        context.saveGState()
        context.setShadow(offset: .zero, blur: 18 * unit, color: rgb(0xFFB36B))
        context.setFillColor(rgb(0xFFD08A))
        context.fillEllipse(in: CGRect(x: 23 * unit, y: side - 60 * unit, width: 34 * unit, height: 34 * unit))
        context.restoreGState()
        // Its light on the water: thin lines in a narrowing band.
        context.saveGState()
        let top = side - 49 * unit
        context.move(to: CGPoint(x: 0.3 * side, y: top))
        context.addLine(to: CGPoint(x: 0.7 * side, y: top))
        context.addLine(to: CGPoint(x: 0.58 * side, y: 0))
        context.addLine(to: CGPoint(x: 0.42 * side, y: 0))
        context.closePath()
        context.clip()
        context.setFillColor(rgb(0xFFD08A, alpha: 0.45))
        var y = top
        while y > 0 {
            context.fill(CGRect(x: 0, y: y - 1.5 * unit, width: side, height: 1.5 * unit))
            y -= 5 * unit
        }
        context.restoreGState()
    }

    /// Rings around a small planet on deep blue.
    static let orbitCover: Data? = png(side: 240) { context, side in
        let colours: [(CGFloat, UInt32)] = [(0, 0x1C2350), (0.55, 0x3B2A6E), (1, 0x7A3B78)]
        let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colours.map { rgb($0.1) } as CFArray,
            locations: colours.map(\.0))!
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: side), end: CGPoint(x: side, y: 0), options: [])
        let centre = CGPoint(x: side * 0.5, y: side * 0.5)
        context.setLineWidth(side * 0.012)
        for (index, radius) in [0.18, 0.28, 0.38, 0.5].enumerated() {
            context.setStrokeColor(rgb(0xBFD7FF, alpha: 0.5 - Double(index) * 0.1))
            context.strokeEllipse(
                in: CGRect(
                    x: centre.x - side * radius, y: centre.y - side * radius * 0.42, width: side * radius * 2,
                    height: side * radius * 0.84))
        }
        context.saveGState()
        context.setShadow(offset: .zero, blur: side * 0.08, color: rgb(0x9FC2FF))
        context.setFillColor(rgb(0xEAF1FF))
        context.fillEllipse(in: CGRect(x: centre.x - side * 0.09, y: centre.y - side * 0.09, width: side * 0.18, height: side * 0.18))
        context.restoreGState()
        context.setFillColor(rgb(0xFFD08A))
        context.fillEllipse(in: CGRect(x: side * 0.8, y: side * 0.62, width: side * 0.05, height: side * 0.05))
    }

    private static func rgb(_ hex: UInt32, alpha: Double = 1) -> CGColor {
        CGColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    /// A square picture drawn by `draw` (origin at the bottom left), encoded as PNG like a player's artwork.
    private static func png(side: CGFloat, _ draw: (CGContext, CGFloat) -> Void) -> Data? {
        guard
            let context = CGContext(
                data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        draw(context, side)
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
