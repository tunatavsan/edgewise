import AppKit
import EdgewiseCore
import SwiftUI

/// How strongly a zone shows on the glass, in two parts that each move on their own curve: the pointer over it
/// (`Motion.hover`) and its selection (`Motion.select`). 0 is not at all. Calibration's target is a light of its own
/// that glides from zone to zone (`PadView`'s `TargetPulse`).
struct ZoneLevel: Equatable {
    var hover: Double = 0
    var select: Double = 0

    var data: AnimatablePair<Double, Double> {
        get { AnimatablePair(hover, select) }
        set {
            hover = newValue.first
            select = newValue.second
        }
    }

    /// The stronger part: how far the zone's mark has turned to its hue.
    var emphasis: Double { min(1, max(hover, select)) }
    var isZero: Bool { hover < 0.001 && select < 0.001 }
}

/// The trackpad, drawn to scale as the object it is: a slab of glass in an aluminium chamfer, with the zones engraved
/// as hairlines. A zone's light (`ZoneGlow`) and its etched mark (`ZoneMark`) are layers of their own, so each can
/// move on its own curve, and so the marks can sit above the live fingers and stay legible under them.
///
/// All geometry follows the real surface: the glass's corner radius and the chamfer are millimetres, so a Magic
/// Trackpad and a MacBook trackpad look like themselves.
struct PadSlab: View {
    let settings: EdgewiseSettings
    let surface: Surface
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let layout = PadLayout(settings: settings, surface: surface)
        let ink = Ink(dark: colorScheme == .dark, increased: contrast == .increased)
        Canvas(rendersAsynchronously: false) { context, size in
            let geometry = PadGeometry(size: size, surface: surface)
            drawBody(&context, geometry, ink)
            var glass = context
            glass.clip(to: geometry.glassPath)
            drawEngraving(&glass, geometry, layout, ink)
        }
        .background {
            // Depth: a tight contact shadow and a wide soft one, as from an overhead light.
            GeometryReader { proxy in
                RoundedRectangle(cornerRadius: PadGeometry(size: proxy.size, surface: surface).outerRadius, style: .continuous)
                    .fill(Color.black)
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.6 : 0.22), radius: 1.5, y: 1)
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.55 : 0.16), radius: 34, y: 22)
            }
            .accessibilityHidden(true)
        }
        .accessibilityElement()
        .accessibilityLabel("Trackpad, \(Format.size(surface))")
    }

    // MARK: Body

    private func drawBody(_ context: inout GraphicsContext, _ geometry: PadGeometry, _ ink: Ink) {
        // The chamfer: polished aluminium catching the light at the top and falling into shade at the bottom.
        context.fill(
            geometry.outerPath,
            with: .linearGradient(
                Gradient(colors: ink.chamfer), startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: 0, y: geometry.size.height)))
        // The glass.
        context.fill(
            geometry.glassPath,
            with: .linearGradient(
                Gradient(colors: ink.glass), startPoint: geometry.glass.origin,
                endPoint: CGPoint(x: geometry.glass.minX, y: geometry.glass.maxY)))
        var glass = context
        glass.clip(to: geometry.glassPath)
        // The etched finish: fine grain, too small to see as dots.
        glass.opacity = ink.grainOpacity
        glass.fill(geometry.glassPath, with: .tiledImage(Grain.image, scale: 0.5))
        glass.opacity = 1
        // A broad sheen from the upper left.
        glass.fill(
            geometry.glassPath,
            with: .linearGradient(
                Gradient(colors: [ink.sheen, ink.sheen.opacity(0)]),
                startPoint: geometry.glass.origin,
                endPoint: CGPoint(x: geometry.glass.minX + geometry.glass.width * 0.45, y: geometry.glass.maxY)))
        // The glass sits a hair below the chamfer: shade along its top edge, a lit line along its bottom.
        glass.stroke(
            geometry.glassPath.offsetBy(dx: 0, dy: 0.75), with: .color(ink.innerShade), lineWidth: 1.5)
        glass.stroke(
            geometry.glassPath.offsetBy(dx: 0, dy: -0.75), with: .color(ink.innerLight), lineWidth: 1)
    }

    private func drawEngraving(_ context: inout GraphicsContext, _ geometry: PadGeometry, _ layout: PadLayout, _ ink: Ink) {
        var path = Path()
        for (a, b) in layout.engraving {
            path.move(to: geometry.point(a))
            path.addLine(to: geometry.point(b))
        }
        // A cut in glass: a dark groove with light caught on its lower lip.
        context.stroke(path.offsetBy(dx: 0, dy: 0.8), with: .color(ink.engraveLight), lineWidth: 1)
        context.stroke(path, with: .color(ink.engraveDark), lineWidth: 1)
    }
}

/// A zone's light on the glass: its hue rising from the pad's edge into the zone, and its engraved outline lit, as
/// strongly as its `level`. Drawn over the slab and under the fingers.
struct ZoneGlow: View, Animatable {
    let zone: PadZone
    let layout: PadLayout
    let tint: Color
    var level: ZoneLevel

    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { level.data }
        set { level.data = newValue }
    }

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, size in
            guard !level.isZero, let rect = layout.reach(of: zone) else { return }
            let geometry = PadGeometry(size: size, surface: layout.surface)
            context.clip(to: geometry.glassPath)
            let frame = geometry.rect(rect)
            let strength = max(0.14 * level.hover, 0.3 * level.select)
            let (start, end) = Self.lightDirection(zone, frame)
            context.fill(
                Path(frame),
                with: .linearGradient(
                    Gradient(colors: [tint.opacity(strength), tint.opacity(strength * 0.3)]), startPoint: start,
                    endPoint: end))
            var path = Path()
            for (a, b) in PadLayout.sides(of: rect) {
                path.move(to: geometry.point(a))
                path.addLine(to: geometry.point(b))
            }
            // The groove lights up: a soft bloom along it once the zone is chosen, then a fine bright line in it.
            let chosen = min(1, level.select)
            if chosen > 0.01 {
                context.drawLayer { glow in
                    glow.addFilter(.blur(radius: 3))
                    glow.stroke(path, with: .color(tint.opacity(0.55 * chosen)), lineWidth: 3)
                }
            }
            let line = min(0.95, max(0.5 * level.hover, 0.95 * chosen))
            context.stroke(path, with: .color(tint.opacity(line)), lineWidth: 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Light rises from the pad's own edge into the zone.
    private static func lightDirection(_ zone: PadZone, _ frame: CGRect) -> (CGPoint, CGPoint) {
        switch zone {
        case .edge(.left): (CGPoint(x: frame.minX, y: frame.midY), CGPoint(x: frame.maxX, y: frame.midY))
        case .edge(.right): (CGPoint(x: frame.maxX, y: frame.midY), CGPoint(x: frame.minX, y: frame.midY))
        case .top, .corner: (CGPoint(x: frame.midX, y: frame.minY), CGPoint(x: frame.midX, y: frame.maxY))
        default: (CGPoint(x: frame.midX, y: frame.maxY), CGPoint(x: frame.midX, y: frame.minY))
        }
    }
}

/// A zone's etched mark: its glyph, and in the strip and the top its word, turning to the zone's hue as it is
/// emphasised. Drawn above the live fingers with a halo of the glass's own colour, so a finger resting on a word never
/// hides it.
///
/// The bottom strip carries both of its gestures: each third its tap's glyph and word, and at the strip's two ends the
/// flick's, with a chevron pointing the way the finger goes.
struct ZoneMark: View, Animatable {
    let zone: PadZone
    let layout: PadLayout
    let look: ZoneLook
    var level: ZoneLevel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { level.data }
        set { level.data = newValue }
    }

    var body: some View {
        let ink = Ink(dark: colorScheme == .dark, increased: contrast == .increased)
        Canvas(rendersAsynchronously: false) { context, size in
            let geometry = PadGeometry(size: size, surface: layout.surface)
            context.clip(to: geometry.glassPath)
            // The halo: the glass's own colour close around every stroke, so the mark reads over a finger's light.
            context.addFilter(.shadow(color: ink.halo, radius: 2.2))
            context.addFilter(.shadow(color: ink.halo.opacity(0.6), radius: 5))
            draw(&context, geometry, ink)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(_ context: inout GraphicsContext, _ geometry: PadGeometry, _ ink: Ink) {
        let unit = geometry.millimetre
        let glyphSize = Self.glyphSize(unit)
        let labelSize = min(max(unit * 2.15, 9.5), 12)
        let emphasis = look.active ? level.emphasis : 0
        let colour = (look.active ? ink.mark : ink.markOff).mix(with: look.category.tint, by: emphasis)
        let labelColour = (look.active ? ink.label : ink.markOff).mix(with: look.category.tint, by: emphasis)

        func glyph(_ symbol: String, _ colour: Color) -> GraphicsContext.ResolvedImage {
            var image = context.resolve(Image(systemName: symbol))
            image.shading = .color(colour)
            return image
        }
        func label(_ text: String) -> GraphicsContext.ResolvedText {
            context.resolve(Text(text).font(.system(size: labelSize, weight: .medium)).foregroundStyle(labelColour))
        }
        func draw(_ image: GraphicsContext.ResolvedImage, at point: CGPoint, size: CGFloat) {
            let natural = image.size
            let scale = size / max(natural.width, natural.height, 1)
            let drawn = CGSize(width: natural.width * scale, height: natural.height * scale)
            context.draw(
                image, in: CGRect(x: point.x - drawn.width / 2, y: point.y - drawn.height / 2, width: drawn.width, height: drawn.height))
        }

        switch zone {
        case .edge, .corner:
            guard let rect = layout.rects[zone] else { return }
            let frame = geometry.rect(rect)
            draw(glyph(look.marks[0].symbol, colour), at: CGPoint(x: frame.midX, y: frame.midY), size: glyphSize)
        case .bottom(let third):
            guard let rect = layout.rects[zone], rect.height > 0 else { return }
            let frame = geometry.rect(rect)
            let text = label(look.marks[0].label)
            let stacked = frame.height > glyphSize + labelSize + 14
            let width = stacked ? max(glyphSize, text.measure(in: frame.size).width) : glyphSize
            let x = Self.markCentre(third, frame: frame, width: width, layout: layout, geometry: geometry, glyphSize: glyphSize)
            if stacked {
                let gap: CGFloat = 5
                let total = glyphSize + gap + labelSize
                draw(glyph(look.marks[0].symbol, colour), at: CGPoint(x: x, y: frame.midY - total / 2 + glyphSize / 2), size: glyphSize)
                context.draw(text, at: CGPoint(x: x, y: frame.midY + total / 2 - labelSize / 2), anchor: .center)
            } else {
                draw(glyph(look.marks[0].symbol, colour), at: CGPoint(x: x, y: frame.midY), size: glyphSize)
            }
        case .top:
            guard let rect = layout.rects[zone] else { return }
            let frame = geometry.rect(rect)
            let text = label(look.marks[0].label)
            let width = text.measure(in: frame.size).width
            let gap: CGFloat = 7
            let total = glyphSize + gap + width
            draw(glyph(look.marks[0].symbol, colour), at: CGPoint(x: frame.midX - total / 2 + glyphSize / 2, y: frame.midY), size: glyphSize)
            context.draw(text, at: CGPoint(x: frame.midX + total / 2, y: frame.midY), anchor: .trailing)
        case .flick:
            // At each end of the strip: a chevron pointing the way the finger flicks, then what that flick does.
            let small = glyphSize * Self.flickScale
            for (direction, mark) in [(SwipeDirection.left, look.marks[0]), (.right, look.marks[1])] {
                guard let end = layout.flickEnds[direction] else { continue }
                let frame = geometry.rect(end)
                guard frame.height > small else { continue }
                let toLeft = direction == .left
                let chevronX = toLeft ? frame.minX + Self.flickInset : frame.maxX - Self.flickInset
                let glyphX = toLeft ? chevronX + Self.chevronWidth + small / 2 : chevronX - Self.chevronWidth - small / 2
                // The chevron is drawn, not set as a glyph, so its weight can match the glyph beside it.
                let tall = small * 0.62, deep = tall * 0.45
                let tip = CGPoint(x: chevronX + (toLeft ? 1 : -1), y: frame.midY)
                let back = tip.x + (toLeft ? deep : -deep)
                var chevron = Path()
                chevron.move(to: CGPoint(x: back, y: tip.y - tall / 2))
                chevron.addLine(to: tip)
                chevron.addLine(to: CGPoint(x: back, y: tip.y + tall / 2))
                context.stroke(chevron, with: .color(colour), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                draw(glyph(mark.symbol, colour), at: CGPoint(x: glyphX, y: frame.midY), size: small)
            }
        }
    }

    static func glyphSize(_ millimetre: CGFloat) -> CGFloat { min(max(millimetre * 2.9, 11), 17) }
    /// The flick's glyphs, a size below the taps': the strip's second gesture.
    static let flickScale: CGFloat = 0.86
    static let flickInset: CGFloat = 10
    static let chevronWidth: CGFloat = 8

    /// How far in from the strip's end the flick's mark reaches, points.
    static func flickMarkWidth(glyphSize: CGFloat) -> CGFloat {
        flickInset + chevronWidth + glyphSize * flickScale
    }

    /// The centre of a third's mark: the middle of the third, moved inwards when the flick's mark at the strip's end
    /// would otherwise touch it.
    private static func markCentre(
        _ third: BottomZone, frame: CGRect, width: CGFloat, layout: PadLayout, geometry: PadGeometry, glyphSize: CGFloat
    ) -> CGFloat {
        let clearance = flickMarkWidth(glyphSize: glyphSize) + 10
        switch third {
        case .left: return max(frame.midX, geometry.glass.minX + clearance + width / 2)
        case .right: return min(frame.midX, geometry.glass.maxX - clearance - width / 2)
        case .middle: return frame.midX
        }
    }
}

extension PadLayout {
    /// The sides of a zone that are not on the pad's outline (the outline is the chamfer's).
    static func sides(of rect: CGRect) -> [(CGPoint, CGPoint)] {
        let epsilon = 0.0001
        var sides: [(CGPoint, CGPoint)] = []
        if rect.minY > epsilon { sides.append((CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY))) }
        if rect.maxY < 1 - epsilon { sides.append((CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY))) }
        if rect.minX > epsilon { sides.append((CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY))) }
        if rect.maxX < 1 - epsilon { sides.append((CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY))) }
        return sides
    }
}

/// Where the parts of the slab fall in a view of a given size.
struct PadGeometry {
    let size: CGSize
    let surface: Surface

    /// Points per millimetre of glass.
    var millimetre: CGFloat { size.width / CGFloat(surface.widthMillimetres) }
    /// The visible chamfer around the glass.
    var chamfer: CGFloat { max(1.5, min(3, millimetre * 0.5)) }
    var outerRadius: CGFloat { Self.radius(widthPoints: size.width, surface: surface) }
    var glass: CGRect { CGRect(origin: .zero, size: size).insetBy(dx: chamfer, dy: chamfer) }
    var glassRadius: CGFloat { max(0, outerRadius - chamfer) }

    var outerPath: Path {
        Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: outerRadius, style: .continuous)
    }

    var glassPath: Path { Path(roundedRect: glass, cornerRadius: glassRadius, style: .continuous) }

    static func radius(widthPoints: CGFloat, surface: Surface) -> CGFloat {
        widthPoints / CGFloat(surface.widthMillimetres) * Theme.Metrics.padCornerMillimetres
    }

    /// A normalised point (y up) on the glass.
    func point(_ point: CGPoint) -> CGPoint {
        CGPoint(x: glass.minX + point.x * glass.width, y: glass.minY + (1 - point.y) * glass.height)
    }

    /// A normalised rectangle (y up) on the glass.
    func rect(_ rect: CGRect) -> CGRect {
        PadLayout.viewRect(rect, in: glass.size).offsetBy(dx: glass.minX, dy: glass.minY)
    }
}

/// The slab's colours: space-black glass on graphite in dark, silver glass on light grey in light.
private struct Ink {
    let chamfer: [Color]
    let glass: [Color]
    let sheen: Color
    let innerShade: Color
    let innerLight: Color
    let engraveDark: Color
    let engraveLight: Color
    let mark: Color
    let label: Color
    let markOff: Color
    /// Close around a mark's strokes, so it reads over a finger's light: the glass's own colour.
    let halo: Color
    let grainOpacity: Double

    init(dark: Bool, increased: Bool) {
        if dark {
            chamfer = [Color(white: 0.46), Color(white: 0.2), Color(white: 0.1)]
            glass = [Color(red: 0.17, green: 0.172, blue: 0.188), Color(red: 0.118, green: 0.12, blue: 0.133)]
            sheen = .white.opacity(0.055)
            innerShade = .black.opacity(0.55)
            innerLight = .white.opacity(0.05)
            engraveDark = .black.opacity(increased ? 0.9 : 0.62)
            engraveLight = .white.opacity(increased ? 0.16 : 0.075)
            mark = .white.opacity(increased ? 0.75 : 0.36)
            label = .white.opacity(increased ? 0.8 : 0.42)
            markOff = .white.opacity(increased ? 0.4 : 0.16)
            halo = Color(red: 0.13, green: 0.135, blue: 0.15)
            grainOpacity = 0.07
        } else {
            chamfer = [.white, Color(white: 0.78), Color(white: 0.6)]
            glass = [Color(red: 0.905, green: 0.91, blue: 0.922), Color(red: 0.84, green: 0.846, blue: 0.862)]
            sheen = .white.opacity(0.55)
            innerShade = .black.opacity(0.12)
            innerLight = .white.opacity(0.7)
            engraveDark = .black.opacity(increased ? 0.45 : 0.16)
            engraveLight = .white.opacity(0.9)
            mark = .black.opacity(increased ? 0.7 : 0.34)
            label = .black.opacity(increased ? 0.75 : 0.45)
            markOff = .black.opacity(increased ? 0.35 : 0.15)
            halo = Color(red: 0.88, green: 0.885, blue: 0.9)
            grainOpacity = 0.09
        }
    }
}

/// A tile of fine grain for the etched glass, made once.
@MainActor enum Grain {
    static let image: Image = {
        let side = 128
        var generator = SplitMix(seed: 0x5EED)
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        for index in 0..<(side * side) {
            let value = UInt8(truncatingIfNeeded: generator.next() >> 56)
            pixels[index * 4] = value
            pixels[index * 4 + 1] = value
            pixels[index * 4 + 2] = value
            pixels[index * 4 + 3] = 255
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)
        let image = provider.flatMap {
            CGImage(
                width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
        guard let image else { return Image(systemName: "circle") }
        return Image(decorative: image, scale: 2)
    }()

    /// A small deterministic generator, so the grain is the same on every launch and in every snapshot.
    private struct SplitMix {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
