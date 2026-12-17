import AppKit
import EdgewiseCore
import SwiftUI

/// How strongly a zone is shown on the glass.
enum ZoneEmphasis: Equatable {
    /// The pointer is over it.
    case hover
    /// It is selected in the inspector.
    case selected
    /// Calibration asks for it.
    case target
}

/// The trackpad, drawn to scale as the object it is: a slab of glass in an aluminium chamfer, with the zones engraved
/// as hairlines and etched marks. Colour appears only where a zone is hovered, selected or asked for; a finger's light
/// comes from `LiveContacts` on top.
///
/// All geometry follows the real surface: the glass's corner radius and the chamfer are millimetres, so a Magic
/// Trackpad and a MacBook trackpad look like themselves.
struct PadSlab: View {
    let settings: EdgewiseSettings
    let surface: Surface
    var emphasis: [PadZone: ZoneEmphasis] = [:]
    /// Etched marks (glyphs and words) on the zones.
    var showsMarks = true
    /// Edgewise is off: the glass stays, the marks fade.
    var dimmed = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let layout = PadLayout(settings: settings, surface: surface)
        let looks = Dictionary(uniqueKeysWithValues: PadZone.all.map { ($0, ZoneLook.make($0, settings: settings)) })
        let ink = Ink(dark: colorScheme == .dark, increased: contrast == .increased)
        Canvas(rendersAsynchronously: false) { context, size in
            let geometry = PadGeometry(size: size, surface: surface)
            drawBody(&context, geometry, ink)
            var glass = context
            glass.clip(to: geometry.glassPath)
            drawLights(&glass, geometry, layout, looks)
            drawEngraving(&glass, geometry, layout, ink)
            drawOutlines(&glass, geometry, layout, looks)
            if showsMarks { drawMarks(&glass, geometry, layout, looks, ink) }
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

    // MARK: Zones

    private func drawLights(
        _ context: inout GraphicsContext, _ geometry: PadGeometry, _ layout: PadLayout, _ looks: [PadZone: ZoneLook]
    ) {
        for (zone, emphasis) in emphasis {
            guard let rect = layout.reach(of: zone), let look = looks[zone], !dimmed else { continue }
            let tint = look.active ? look.category.tint : ActionCategory.none.tint
            let frame = geometry.rect(rect)
            let strength: Double =
                switch emphasis {
                case .hover: 0.14
                case .selected: 0.3
                case .target: 0.36
                }
            let (start, end) = lightDirection(zone, frame)
            context.fill(
                Path(frame),
                with: .linearGradient(
                    Gradient(colors: [tint.opacity(strength), tint.opacity(strength * 0.3)]), startPoint: start,
                    endPoint: end))
        }
    }

    /// Light rises from the pad's own edge into the zone.
    private func lightDirection(_ zone: PadZone, _ frame: CGRect) -> (CGPoint, CGPoint) {
        switch zone {
        case .edge(.left): (CGPoint(x: frame.minX, y: frame.midY), CGPoint(x: frame.maxX, y: frame.midY))
        case .edge(.right): (CGPoint(x: frame.maxX, y: frame.midY), CGPoint(x: frame.minX, y: frame.midY))
        case .top, .corner: (CGPoint(x: frame.midX, y: frame.minY), CGPoint(x: frame.midX, y: frame.maxY))
        default: (CGPoint(x: frame.midX, y: frame.maxY), CGPoint(x: frame.midX, y: frame.minY))
        }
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

    private func drawOutlines(
        _ context: inout GraphicsContext, _ geometry: PadGeometry, _ layout: PadLayout, _ looks: [PadZone: ZoneLook]
    ) {
        guard !dimmed else { return }
        for (zone, emphasis) in emphasis {
            guard let rect = layout.reach(of: zone), let look = looks[zone] else { continue }
            let tint = look.active ? look.category.tint : ActionCategory.none.tint
            var path = Path()
            for (a, b) in PadLayout.sides(of: rect) {
                path.move(to: geometry.point(a))
                path.addLine(to: geometry.point(b))
            }
            // The groove lights up: a soft bloom along it, then a fine bright line in it.
            let opacity: Double = emphasis == .hover ? 0.5 : 0.95
            if emphasis != .hover {
                context.drawLayer { glow in
                    glow.addFilter(.blur(radius: 3))
                    glow.stroke(path, with: .color(tint.opacity(0.55)), lineWidth: 3)
                }
            }
            context.stroke(path, with: .color(tint.opacity(opacity)), lineWidth: 1)
        }
    }

    private func drawMarks(
        _ context: inout GraphicsContext, _ geometry: PadGeometry, _ layout: PadLayout, _ looks: [PadZone: ZoneLook],
        _ ink: Ink
    ) {
        let unit = geometry.millimetre
        let glyphSize = min(max(unit * 2.9, 11), 17)
        let labelSize = min(max(unit * 2.15, 9.5), 12)
        for zone in PadZone.all {
            guard let rect = layout.rects[zone], let look = looks[zone], rect.width > 0, rect.height > 0 else { continue }
            let frame = geometry.rect(rect)
            let emphasized = emphasis[zone] != nil && !dimmed && look.active
            let colour = emphasized ? look.category.tint : (look.active ? ink.mark : ink.markOff)
            let labelColour = emphasized ? look.category.tint : (look.active ? ink.label : ink.markOff)
            let opacity = dimmed ? 0.45 : 1
            var layer = context
            layer.opacity = opacity

            func glyph(_ symbol: String) -> GraphicsContext.ResolvedImage {
                var image = layer.resolve(Image(systemName: symbol))
                image.shading = .color(colour)
                return image
            }
            func label(_ text: String, size: CGFloat) -> GraphicsContext.ResolvedText {
                layer.resolve(
                    Text(text).font(.system(size: size, weight: .medium)).foregroundStyle(labelColour))
            }
            func draw(_ image: GraphicsContext.ResolvedImage, at point: CGPoint, size: CGFloat) {
                let natural = image.size
                let scale = size / max(natural.width, natural.height, 1)
                let drawn = CGSize(width: natural.width * scale, height: natural.height * scale)
                layer.draw(image, in: CGRect(x: point.x - drawn.width / 2, y: point.y - drawn.height / 2, width: drawn.width, height: drawn.height))
            }

            switch zone {
            case .edge, .corner:
                draw(glyph(look.marks[0].symbol), at: CGPoint(x: frame.midX, y: frame.midY), size: glyphSize)
            case .bottom:
                let text = label(look.marks[0].label, size: labelSize)
                let stacked = frame.height > glyphSize + labelSize + 14
                if stacked {
                    let gap: CGFloat = 5
                    let total = glyphSize + gap + labelSize
                    draw(glyph(look.marks[0].symbol), at: CGPoint(x: frame.midX, y: frame.midY - total / 2 + glyphSize / 2), size: glyphSize)
                    layer.draw(text, at: CGPoint(x: frame.midX, y: frame.midY + total / 2 - labelSize / 2), anchor: .center)
                } else {
                    draw(glyph(look.marks[0].symbol), at: CGPoint(x: frame.midX, y: frame.midY), size: glyphSize)
                }
            case .top:
                let text = label(look.marks[0].label, size: labelSize)
                let width = text.measure(in: frame.size).width
                let gap: CGFloat = 7
                let total = glyphSize + gap + width
                draw(glyph(look.marks[0].symbol), at: CGPoint(x: frame.midX - total / 2 + glyphSize / 2, y: frame.midY), size: glyphSize)
                layer.draw(text, at: CGPoint(x: frame.midX + total / 2, y: frame.midY), anchor: .trailing)
            case .flick:
                guard frame.height > glyphSize else { continue }
                let inset = max(frame.width * 0.06, 18)
                let gap: CGFloat = 6
                if look.active || !settings.bottom.flicks {
                    // Left: the flick to the left. Right: the flick to the right.
                    let left = look.marks[0], right = look.marks[1]
                    let leftText = label(left.label, size: labelSize)
                    draw(glyph(left.symbol), at: CGPoint(x: frame.minX + inset + glyphSize / 2, y: frame.midY), size: glyphSize * 0.9)
                    layer.draw(leftText, at: CGPoint(x: frame.minX + inset + glyphSize + gap, y: frame.midY), anchor: .leading)
                    let rightText = label(right.label, size: labelSize)
                    draw(glyph(right.symbol), at: CGPoint(x: frame.maxX - inset - glyphSize / 2, y: frame.midY), size: glyphSize * 0.9)
                    layer.draw(rightText, at: CGPoint(x: frame.maxX - inset - glyphSize - gap, y: frame.midY), anchor: .trailing)
                    draw(glyph("arrow.left.and.right"), at: CGPoint(x: frame.midX, y: frame.midY), size: glyphSize * 0.85)
                }
            }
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
