import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

/// A colour of light on the dark glass.
struct HUDColor: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    static let white = HUDColor(red: 1, green: 1, blue: 1)
    /// The warm white the boost glows in.
    static let warm = HUDColor(red: 1, green: 0.76, blue: 0.4)
    /// A command that did not go through, or a reason the boost stays off.
    static let caution = HUDColor(red: 1, green: 0.66, blue: 0.36)

    func mixed(with other: HUDColor, _ share: Double) -> HUDColor {
        let t = clamp01(share)
        return HUDColor(
            red: red + (other.red - red) * t, green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t)
    }

    func cg(_ alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: clamp01(alpha))
    }

    /// Scaled toward black, keeping the hue: a dark ground in this colour.
    func dimmed(_ brightness: Double) -> HUDColor {
        HUDColor(red: red * brightness, green: green * brightness, blue: blue * brightness)
    }

    /// The colour made fit to glow on black: as bright as it can be, its hue kept, never fully saturated. A grey
    /// glows a quiet white.
    var asLight: HUDColor {
        let top = max(red, green, blue)
        let bottom = min(red, green, blue)
        guard top > 0.02, (top - bottom) / top > 0.08 else { return HUDColor(red: 0.86, green: 0.86, blue: 0.88) }
        let saturation = min((top - bottom) / top, 0.72)
        let lifted = HUDColor(red: red / top, green: green / top, blue: blue / top)
        let current = 1 - bottom / top
        let keep = saturation / current
        return HUDColor(
            red: 1 - (1 - lifted.red) * keep, green: 1 - (1 - lifted.green) * keep, blue: 1 - (1 - lifted.blue) * keep)
    }

    /// The colour a picture is known by: its vivid pixels weigh the most, so a cover's accent is not the grey
    /// average of everything in it. Nil for an image that cannot be read.
    static func accent(of image: CGImage) -> HUDColor? {
        let side = 12
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var weighted = (red: 0.0, green: 0.0, blue: 0.0, weight: 0.0)
        var plain = (red: 0.0, green: 0.0, blue: 0.0, count: 0.0)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[index + 3]) / 255
            guard alpha > 0.5 else { continue }
            let r = Double(pixels[index]) / 255 / alpha
            let g = Double(pixels[index + 1]) / 255 / alpha
            let b = Double(pixels[index + 2]) / 255 / alpha
            let top = max(r, g, b)
            let saturation = top > 0 ? (top - min(r, g, b)) / top : 0
            let weight = saturation * saturation * top * (top > 0.12 ? 1 : 0)
            weighted = (weighted.red + r * weight, weighted.green + g * weight, weighted.blue + b * weight,
                weighted.weight + weight)
            plain = (plain.red + r, plain.green + g, plain.blue + b, plain.count + 1)
        }
        if weighted.weight > 0.4 {
            return HUDColor(
                red: weighted.red / weighted.weight, green: weighted.green / weighted.weight,
                blue: weighted.blue / weighted.weight)
        }
        guard plain.count > 0 else { return nil }
        return HUDColor(red: plain.red / plain.count, green: plain.green / plain.count, blue: plain.blue / plain.count)
    }
}

// MARK: - Type

/// The HUD's type styles.
enum HUDFont: Hashable, Sendable {
    case levelNumber, levelUnit, levelCaption, unavailable
    case title, artist, album, time, chip, failure
    case scrubTitle, monogram
    case toastTitle, toastDetail

    var font: NSFont {
        switch self {
        case .levelNumber: Self.make(17, .semibold, rounded: true, tabular: true)
        case .levelUnit: Self.make(11, .medium, rounded: true)
        case .levelCaption: Self.make(11.5, .medium)
        case .unavailable: Self.make(13, .medium, rounded: true)
        case .title: Self.make(15, .semibold)
        case .artist: Self.make(13, .medium)
        case .album: Self.make(11.5, .regular)
        case .time: Self.make(10.5, .medium, rounded: true, tabular: true)
        case .chip: Self.make(12.5, .semibold, rounded: true, tabular: true)
        case .failure: Self.make(12.5, .semibold)
        case .scrubTitle: Self.make(12.5, .semibold)
        case .monogram: Self.make(18, .semibold, rounded: true)
        case .toastTitle: Self.make(14, .semibold)
        case .toastDetail: Self.make(12, .medium)
        }
    }

    private static func make(_ size: CGFloat, _ weight: NSFont.Weight, rounded: Bool = false, tabular: Bool = false)
        -> NSFont
    {
        var descriptor = NSFont.systemFont(ofSize: size, weight: weight).fontDescriptor
        if rounded, let design = descriptor.withDesign(.rounded) { descriptor = design }
        if tabular {
            // Every digit as wide as every other, so a number that changes never shifts.
            descriptor = descriptor.addingAttributes([
                .featureSettings: [
                    [
                        NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                        NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
                    ]
                ]
            ])
        }
        return NSFont(descriptor: descriptor, size: size) ?? NSFont.systemFont(ofSize: size, weight: weight)
    }
}

/// A line of type, laid out once and drawn in whatever colour the context fills with.
struct HUDLine {
    let text: String
    let font: HUDFont
    let line: CTLine
    let width: CGFloat
    let ascent: CGFloat
    let descent: CGFloat
}

// MARK: - Pictures

/// A picture drawn at the display's scale, with its size in points.
struct HUDImage {
    let image: CGImage
    let size: CGSize
}

/// A song's artwork, decoded once: sharp, soft (for coming into focus), and the colour it glows in.
final class HUDArtwork {
    let image: CGImage
    let soft: CGImage?
    let accent: HUDColor?

    init?(data: Data) {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 360,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        self.image = image
        soft = Self.soften(image)
        accent = HUDColor.accent(of: image)
    }

    /// The picture out of focus: shrunk to a few pixels and drawn back up smoothly, which blurs it evenly and costs
    /// almost nothing, once.
    private static func soften(_ image: CGImage) -> CGImage? {
        func draw(_ image: CGImage, side: Int) -> CGImage? {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return context.makeImage()
        }
        return draw(image, side: 40).flatMap { draw($0, side: 10) }.flatMap { draw($0, side: 40) }
            .flatMap { draw($0, side: 160) }
    }
}

/// Type, symbols, app icons and artwork, each made once and kept.
@MainActor final class HUDAssets {
    static let shared = HUDAssets()

    private var lines: [LineKey: HUDLine] = [:]
    private var outlines: [LineKey: CGPath] = [:]
    private var symbols: [SymbolKey: HUDImage] = [:]
    private var icons: [IconKey: HUDImage] = [:]
    private var iconColours: [String: HUDColor] = [:]
    private var artworks: [(key: String, artwork: HUDArtwork)] = []

    private struct LineKey: Hashable {
        var text: String
        var font: HUDFont
    }

    private struct SymbolKey: Hashable {
        var name: String
        var size: CGFloat
        var weight: CGFloat
        var variable: Double?
        var scale: CGFloat
    }

    private struct IconKey: Hashable {
        var bundleID: String
        var size: CGFloat
        var scale: CGFloat
    }

    func line(_ text: String, _ font: HUDFont) -> HUDLine {
        let key = LineKey(text: text, font: font)
        if let kept = lines[key] { return kept }
        if lines.count > 600 { lines.removeAll(keepingCapacity: true) }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font.font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        let made = HUDLine(text: text, font: font, line: line, width: width, ascent: ascent, descent: descent)
        lines[key] = made
        return made
    }

    func width(_ text: String, _ font: HUDFont) -> CGFloat { line(text, font).width }

    /// The outlines of a line's glyphs, its baseline at y 0 and y growing down: type that can be drawn out of focus.
    func outline(_ line: HUDLine) -> CGPath {
        let key = LineKey(text: line.text, font: line.font)
        if let kept = outlines[key] { return kept }
        if outlines.count > 200 { outlines.removeAll(keepingCapacity: true) }
        let path = CGMutablePath()
        for case let run as CTRun in CTLineGetGlyphRuns(line.line) as NSArray {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let value = attributes[kCTFontAttributeName], CFGetTypeID(value as CFTypeRef) == CTFontGetTypeID()
            else { continue }
            let font = value as! CTFont
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            for index in 0..<count {
                guard let glyph = CTFontCreatePathForGlyph(font, glyphs[index], nil) else { continue }
                let place = CGAffineTransform(translationX: positions[index].x, y: -positions[index].y)
                    .scaledBy(x: 1, y: -1)
                path.addPath(glyph, transform: place)
            }
        }
        outlines[key] = path
        return path
    }

    /// An SF Symbol in white, its layers at the system's hierarchical shades; drawn as a mask in any colour.
    func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .semibold, variable: Double? = nil,
        scale: CGFloat) -> HUDImage?
    {
        let key = SymbolKey(name: name, size: size, weight: weight.rawValue, variable: variable, scale: scale)
        if let kept = symbols[key] { return kept }
        let base =
            variable.map { NSImage(systemSymbolName: name, variableValue: $0, accessibilityDescription: nil) }
            ?? NSImage(systemSymbolName: name, accessibilityDescription: nil)
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
            .applying(NSImage.SymbolConfiguration(hierarchicalColor: .white))
        guard let image = base?.withSymbolConfiguration(configuration), let made = Self.raster(image, scale: scale)
        else { return nil }
        symbols[key] = made
        return made
    }

    /// The icon of the app with `bundleID`, at `size`; the generic app icon when no such app is installed.
    func icon(_ bundleID: String, size: CGFloat, scale: CGFloat) -> HUDImage? {
        let key = IconKey(bundleID: bundleID, size: size, scale: scale)
        if let kept = icons[key] { return kept }
        let image = appIcon(bundleID)
        image.size = CGSize(width: size, height: size)
        guard let made = Self.raster(image, scale: scale) else { return nil }
        icons[key] = made
        return made
    }

    /// The colour an app's icon is known by.
    func iconColour(_ bundleID: String) -> HUDColor? {
        if let kept = iconColours[bundleID] { return kept }
        guard let small = icon(bundleID, size: 16, scale: 1), let colour = HUDColor.accent(of: small.image) else {
            return nil
        }
        iconColours[bundleID] = colour
        return colour
    }

    private func appIcon(_ bundleID: String) -> NSImage {
        let workspace = NSWorkspace.shared
        if let url = workspace.urlForApplication(withBundleIdentifier: bundleID) {
            return workspace.icon(forFile: url.path)
        }
        return workspace.icon(for: .application)
    }

    /// Artwork decoded once per picture; the last few are kept, since a flick back brings one again.
    func artwork(_ data: Data, id: String?) -> HUDArtwork? {
        let key = id ?? "\(data.count):\(data.hashValue)"
        if let index = artworks.firstIndex(where: { $0.key == key }) { return artworks[index].artwork }
        guard let made = HUDArtwork(data: data) else { return nil }
        artworks.append((key, made))
        if artworks.count > 6 { artworks.removeFirst() }
        return made
    }

    private static func raster(_ image: NSImage, scale: CGFloat) -> HUDImage? {
        let size = image.size
        let width = Int((size.width * scale).rounded(.up))
        let height = Int((size.height * scale).rounded(.up))
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        guard let made = context.makeImage() else { return nil }
        return HUDImage(image: made, size: size)
    }
}
