// Draws Resources/AppIcon.icns: a trackpad with a glowing amber left edge and blue right edge.
// Run: swift scripts/make-icon.swift
import AppKit

func draw(_ size: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = size / 1024
    // Squircle body inside the 1024 grid's 824 pt safe area.
    let body = CGRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185 * s, yRadius: 185 * s)
    NSGradient(colors: [NSColor(calibratedRed: 0.17, green: 0.18, blue: 0.22, alpha: 1),
                        NSColor(calibratedRed: 0.06, green: 0.06, blue: 0.08, alpha: 1)])!
        .draw(in: shape, angle: -90)
    // Trackpad.
    let pad = CGRect(x: 230 * s, y: 300 * s, width: 564 * s, height: 424 * s)
    let padPath = NSBezierPath(roundedRect: pad, xRadius: 46 * s, yRadius: 46 * s)
    NSGradient(colors: [NSColor(white: 1, alpha: 0.16), NSColor(white: 1, alpha: 0.07)])!.draw(in: padPath, angle: -90)
    NSColor(white: 1, alpha: 0.22).setStroke()
    padPath.lineWidth = 4 * s
    padPath.stroke()
    // Edge bars with glow.
    func bar(x: CGFloat, color: NSColor, fill: CGFloat) {
        let track = CGRect(x: x, y: 340 * s, width: 34 * s, height: 344 * s)
        NSColor(white: 1, alpha: 0.10).setFill()
        NSBezierPath(roundedRect: track, xRadius: 17 * s, yRadius: 17 * s).fill()
        let level = CGRect(x: x, y: track.minY, width: track.width, height: track.height * fill)
        let shadow = NSShadow()
        shadow.shadowColor = color.withAlphaComponent(0.9)
        shadow.shadowBlurRadius = 42 * s
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        color.setFill()
        NSBezierPath(roundedRect: level, xRadius: 17 * s, yRadius: 17 * s).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
    bar(x: 262 * s, color: NSColor(calibratedRed: 1, green: 0.78, blue: 0.25, alpha: 1), fill: 0.72)
    bar(x: 728 * s, color: NSColor(calibratedRed: 0.32, green: 0.62, blue: 1, alpha: 1), fill: 0.48)
    // A fingertip on the right edge.
    let tip = CGRect(x: 705 * s, y: 482 * s, width: 80 * s, height: 80 * s)
    NSColor(white: 1, alpha: 0.85).setFill()
    NSBezierPath(ovalIn: tip).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let set = root.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        let data = draw(CGFloat(base * scale)).representation(using: .png, properties: [:])!
        try! data.write(to: set.appendingPathComponent(name))
    }
}
