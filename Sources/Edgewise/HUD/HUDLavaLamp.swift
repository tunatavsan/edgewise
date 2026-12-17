import CoreGraphics
import SwiftUI

/// The colours a cover glows with on the card: three for the lava lamp's blobs and one for the progress line, drawn
/// from its most vivid hues and lifted so they glow on dark glass. A cover with no colour to speak of (black and
/// white, grey) gets a soft silver-blue light instead.
struct CoverPalette: Equatable, Sendable {
    struct RGB: Equatable, Sendable {
        var r: Double
        var g: Double
        var b: Double

        var color: Color { Color(red: r, green: g, blue: b) }

        func mix(_ other: RGB, _ share: Double) -> RGB {
            RGB(r: r + (other.r - r) * share, g: g + (other.g - g) * share, b: b + (other.b - b) * share)
        }
    }

    var blobs: [RGB]
    var accent: RGB

    static let neutral = CoverPalette(
        blobs: [RGB(r: 0.62, g: 0.7, b: 0.95), RGB(r: 0.72, g: 0.66, b: 0.92), RGB(r: 0.6, g: 0.82, b: 0.9)],
        accent: RGB(r: 0.78, g: 0.84, b: 1))

    func mix(_ other: CoverPalette, _ share: Double) -> CoverPalette {
        CoverPalette(
            blobs: zip(blobs, other.blobs).map { $0.mix($1, share) }, accent: accent.mix(other.accent, share))
    }

    /// The palette of `image`: drawn down to 16 × 16, its pixels sorted into twelve hue buckets weighted by how vivid
    /// they are; the strongest buckets, at least 60° apart where the cover allows, give the blobs.
    static func of(_ image: CGImage) -> CoverPalette {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return .neutral }
        var buckets = [(weight: Double, r: Double, g: Double, b: Double)](repeating: (0, 0, 0, 0), count: 12)
        var vivid = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[index + 3]) / 255
            guard alpha > 0.5 else { continue }
            let rgb = RGB(r: Double(pixels[index]) / 255, g: Double(pixels[index + 1]) / 255, b: Double(pixels[index + 2]) / 255)
            let (hue, saturation, value) = hsv(rgb)
            guard value > 0.14 else { continue }
            let weight = saturation * saturation * (0.35 + value)
            let bucket = min(Int(hue * 12), 11)
            buckets[bucket].weight += weight
            buckets[bucket].r += rgb.r * weight
            buckets[bucket].g += rgb.g * weight
            buckets[bucket].b += rgb.b * weight
            vivid += weight
        }
        // Under about a tenth of the pixels being clearly coloured, the cover reads as grey.
        guard vivid > Double(side * side) * 0.04 else { return .neutral }
        let ranked = buckets.indices.sorted { buckets[$0].weight > buckets[$1].weight }
            .filter { buckets[$0].weight > vivid * 0.04 }
        var chosen: [Int] = []
        for bucket in ranked where chosen.allSatisfy({ hueDistance($0, bucket) >= 2 }) {
            chosen.append(bucket)
            if chosen.count == 3 { break }
        }
        for bucket in ranked where chosen.count < 3 && !chosen.contains(bucket) { chosen.append(bucket) }
        var colours = chosen.map { bucket -> RGB in
            let entry = buckets[bucket]
            return lifted(RGB(r: entry.r / entry.weight, g: entry.g / entry.weight, b: entry.b / entry.weight))
        }
        guard let first = colours.first else { return .neutral }
        // One or two hues: the missing blobs are the strongest one turned a little either way.
        while colours.count < 3 { colours.append(turned(first, by: colours.count == 1 ? 0.07 : -0.07)) }
        return CoverPalette(blobs: colours, accent: first.mix(RGB(r: 1, g: 1, b: 1), 0.25))
    }

    private static func hueDistance(_ a: Int, _ b: Int) -> Int {
        let distance = abs(a - b) % 12
        return min(distance, 12 - distance)
    }

    /// The colour made to glow: saturated enough to read as colour, bright enough to read as light.
    private static func lifted(_ rgb: RGB) -> RGB {
        let (hue, saturation, value) = hsv(rgb)
        return fromHSV(hue, min(max(saturation * 1.15, 0.45), 0.9), max(value, 0.88))
    }

    private static func turned(_ rgb: RGB, by turn: Double) -> RGB {
        let (hue, saturation, value) = hsv(rgb)
        return fromHSV((hue + turn + 1).truncatingRemainder(dividingBy: 1), saturation * 0.85, value)
    }

    static func hsv(_ rgb: RGB) -> (Double, Double, Double) {
        let high = max(rgb.r, rgb.g, rgb.b)
        let low = min(rgb.r, rgb.g, rgb.b)
        let delta = high - low
        guard delta > 1e-6 else { return (0, 0, high) }
        var hue: Double
        if high == rgb.r {
            hue = ((rgb.g - rgb.b) / delta).truncatingRemainder(dividingBy: 6)
        } else if high == rgb.g {
            hue = (rgb.b - rgb.r) / delta + 2
        } else {
            hue = (rgb.r - rgb.g) / delta + 4
        }
        hue /= 6
        if hue < 0 { hue += 1 }
        return (hue, high > 0 ? delta / high : 0, high)
    }

    static func fromHSV(_ hue: Double, _ saturation: Double, _ value: Double) -> RGB {
        let sector = hue * 6
        let chroma = value * saturation
        let x = chroma * (1 - abs(sector.truncatingRemainder(dividingBy: 2) - 1))
        let m = value - chroma
        let (r, g, b): (Double, Double, Double) =
            switch Int(sector) % 6 {
            case 0: (chroma, x, 0)
            case 1: (x, chroma, 0)
            case 2: (0, chroma, x)
            case 3: (0, x, chroma)
            case 4: (x, 0, chroma)
            default: (chroma, 0, x)
            }
        return RGB(r: r + m, g: g + m, b: b + m)
    }
}

/// The card's lava lamp: three blobs of the cover's colours drifting very slowly behind the song (loops of 12 to 26
/// seconds), each breathing a little, added together like light and blurred into one soft field. It runs only while the card is up, at 60 Hz (the
/// blobs move a few points a second, so more would not show); still under Reduce Motion and in snapshots.
struct LavaLamp: View {
    let palette: CoverPalette
    let running: Bool
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Where each blob drifts, as shares of the card: centre, reach, loop periods (seconds) and size.
    private struct Blob {
        var centre: CGPoint
        var reach: CGSize
        var periods: (x: Double, y: Double, breath: Double)
        var size: CGSize
        var phase: Double
    }

    private static let blobs = [
        Blob(
            centre: CGPoint(x: 0.2, y: 0.55), reach: CGSize(width: 0.11, height: 0.22), periods: (21, 16, 13),
            size: CGSize(width: 0.78, height: 1.9), phase: 0),
        Blob(
            centre: CGPoint(x: 0.55, y: 0.45), reach: CGSize(width: 0.15, height: 0.25), periods: (26, 19, 17),
            size: CGSize(width: 0.7, height: 1.7), phase: 2.1),
        Blob(
            centre: CGPoint(x: 0.85, y: 0.6), reach: CGSize(width: 0.1, height: 0.22), periods: (23, 25, 12),
            size: CGSize(width: 0.66, height: 1.8), phase: 4.2),
    ]

    /// The moment snapshots show.
    private static let stillTime = 2.6

    var body: some View {
        if isSnapshot || reduceMotion || !running {
            lamp(at: Self.stillTime)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 60)) { timeline in
                lamp(at: timeline.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    /// Drawn this far past the card on every side, so the heavy blur has colour to pull in at the card's edges
    /// instead of fading to nothing there.
    private static let bleed: CGFloat = 40

    private func lamp(at time: Double) -> some View {
        Canvas { context, full in
            let size = CGSize(width: full.width - 2 * Self.bleed, height: full.height - 2 * Self.bleed)
            context.translateBy(x: Self.bleed, y: Self.bleed)
            context.blendMode = .plusLighter
            for (index, blob) in Self.blobs.enumerated() {
                let colour = palette.blobs[index % palette.blobs.count].color
                let turn = 2 * Double.pi * time
                let x = size.width * (blob.centre.x + blob.reach.width * sin(turn / blob.periods.x + blob.phase))
                let y = size.height * (blob.centre.y + blob.reach.height * sin(turn / blob.periods.y + blob.phase * 1.7))
                let breath = 1 + 0.08 * sin(turn / blob.periods.breath + blob.phase)
                var layer = context
                layer.translateBy(x: x, y: y)
                layer.scaleBy(x: size.width * blob.size.width * breath / 2, y: size.height * blob.size.height * breath / 2)
                layer.fill(
                    Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2)),
                    with: .radialGradient(
                        Gradient(stops: [
                            .init(color: colour.opacity(0.78), location: 0),
                            .init(color: colour.opacity(0.32), location: 0.55),
                            .init(color: colour.opacity(0), location: 1),
                        ]), center: .zero, startRadius: 0, endRadius: 1))
            }
        }
        .padding(-Self.bleed)
        // A heavy blur: the blobs read as one soft field of colour, never as shapes.
        .blur(radius: HUDMetrics.lavaBlur)
        .allowsHitTesting(false)
    }
}
