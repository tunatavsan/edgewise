// Draws Resources/AppIcon.icns: an abstract trackpad on graphite glass, its right edge lit like a level being slid up.
// Run from the repository root: swift scripts/make-icon.swift
import AppKit

/// The macOS icon shape: a superellipse in the 824-point body of the 1024-point grid.
func bodyPath(_ rect: CGRect) -> NSBezierPath {
    let path = NSBezierPath()
    let exponent = 5.0, steps = 720
    let a = rect.width / 2, b = rect.height / 2
    for step in 0...steps {
        let angle = Double(step) / Double(steps) * 2 * .pi
        let c = cos(angle), s = sin(angle)
        let x = a * CGFloat(copysign(pow(abs(c), 2 / exponent), c))
        let y = b * CGFloat(copysign(pow(abs(s), 2 / exponent), s))
        let point = CGPoint(x: rect.midX + x, y: rect.midY + y)
        if step == 0 { path.move(to: point) } else { path.line(to: point) }
    }
    path.close()
    return path
}

func colour(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func withShadow(_ colour: NSColor, blur: CGFloat, offset: CGSize = .zero, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = colour
    shadow.shadowBlurRadius = blur
    shadow.shadowOffset = offset
    shadow.set()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

func draw(_ pixels: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    let s = CGFloat(pixels) / 1024
    context.cgContext.scaleBy(x: s, y: s)
    // Small sizes keep only what still reads: the pad and a thicker lit edge.
    let small = pixels <= 64

    // Body: graphite with a cool cast, a soft light from the top and a lit rim.
    let body = bodyPath(CGRect(x: 100, y: 100, width: 824, height: 824))
    withShadow(NSColor(white: 0, alpha: 0.35), blur: 24, offset: CGSize(width: 0, height: -10)) {
        colour(0x10121A).setFill()
        body.fill()
    }
    NSGraphicsContext.saveGraphicsState()
    body.addClip()
    NSGradient(colors: [colour(0x2A3042), colour(0x161924), colour(0x0B0D14)], atLocations: [0, 0.55, 1],
        colorSpace: .sRGB)!.draw(in: body, angle: -90)
    NSGradient(colors: [colour(0xFFFFFF, 0.10), colour(0xFFFFFF, 0)])!
        .draw(fromCenter: CGPoint(x: 360, y: 900), radius: 0, toCenter: CGPoint(x: 360, y: 900), radius: 620,
            options: [])
    // Light from the lit edge falls on the body around the pad.
    NSGradient(colors: [colour(0x38C6FF, 0.20), colour(0x38C6FF, 0)])!
        .draw(fromCenter: CGPoint(x: 770, y: 560), radius: 0, toCenter: CGPoint(x: 770, y: 560), radius: 430,
            options: [])
    NSGraphicsContext.restoreGraphicsState()
    let rim = body.copy() as! NSBezierPath
    rim.lineWidth = 5
    NSGraphicsContext.saveGraphicsState()
    body.addClip()
    colour(0xFFFFFF, 0.12).setStroke()
    rim.stroke()
    NSGraphicsContext.restoreGraphicsState()

    // The pad, to the 14-inch trackpad's proportions.
    let pad = CGRect(x: 206, y: 322, width: 612, height: 376)
    let padShape = NSBezierPath(roundedRect: pad, xRadius: 46, yRadius: 46)
    withShadow(NSColor(white: 0, alpha: 0.55), blur: 46, offset: CGSize(width: 0, height: -18)) {
        colour(0x1B1F2B).setFill()
        padShape.fill()
    }
    // A lit upper rim and a quiet lower one, like glass catching light.
    NSGraphicsContext.saveGraphicsState()
    padShape.addClip()
    NSGradient(colors: [colour(0xFFFFFF, 0.42), colour(0xFFFFFF, 0.06)])!.draw(in: pad, angle: -90)
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState()
    let inner = NSBezierPath(roundedRect: pad.insetBy(dx: 4, dy: 4), xRadius: 42, yRadius: 42)
    inner.addClip()
    NSGradient(colors: [colour(0x3A4152), colour(0x232836)])!.draw(in: inner, angle: -90)
    NSGradient(colors: [colour(0x52D6FF, 0.34), colour(0x52D6FF, 0)])!
        .draw(fromCenter: CGPoint(x: pad.maxX - 40, y: pad.midY + 30), radius: 0,
            toCenter: CGPoint(x: pad.maxX - 40, y: pad.midY + 30), radius: small ? 300 : 330, options: [])
    NSGraphicsContext.restoreGraphicsState()

    // The lit edge: light running along the inside of the right edge, brightest where the finger is and fading
    // away above it, as if the finger had just drawn it upwards.
    let width: CGFloat = small ? 40 : 16
    let x = pad.maxX - (small ? 52 : 30) - width / 2
    let run = CGRect(x: x, y: pad.minY + 40, width: width, height: pad.height - 80)
    let tipY = run.minY + run.height * 0.68
    let light = NSBezierPath(roundedRect: run, xRadius: width / 2, yRadius: width / 2)
    // Bloom first, from the lit part only.
    let lit = NSBezierPath(
        roundedRect: CGRect(x: run.minX, y: run.minY, width: width, height: tipY - run.minY), xRadius: width / 2,
        yRadius: width / 2)
    for (blur, alpha) in [(110.0, 0.9), (52.0, 0.9), (18.0, 1.0)] {
        withShadow(colour(0x34C3FF, alpha), blur: blur) {
            colour(0x6FDcFF, 0.9).setFill()
            lit.fill()
        }
    }
    NSGraphicsContext.saveGraphicsState()
    light.addClip()
    // Deep blue at the bottom, ice white at the finger, gone just above it.
    NSGradient(
        colors: [colour(0x4D5BFF), colour(0x2FA8FF), colour(0xD8F8FF), colour(0xD8F8FF, 0.25), colour(0xD8F8FF, 0)],
        atLocations: [0, 0.45, 0.68, 0.76, 1], colorSpace: .sRGB)!.draw(in: run, angle: 90)
    NSGraphicsContext.restoreGraphicsState()
    if !small {
        // The fingertip: a hot spot of light, not an object.
        let centre = CGPoint(x: run.midX, y: tipY)
        NSGradient(colors: [colour(0xFFFFFF, 0.95), colour(0xA6EEFF, 0.55), colour(0x34C3FF, 0)], atLocations: [0, 0.3, 1],
            colorSpace: .sRGB)!
            .draw(fromCenter: centre, radius: 0, toCenter: centre, radius: 74, options: [])
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("Edgewise-\(UUID().uuidString).iconset")
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        let data = draw(base * scale).representation(using: .png, properties: [:])!
        try! data.write(to: iconset.appendingPathComponent(name))
    }
}
let output = root.appendingPathComponent("Resources/AppIcon.icns")
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try! iconutil.run()
iconutil.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
print("Wrote \(output.path)")
