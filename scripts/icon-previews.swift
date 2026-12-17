// Renders every Icon Composer document in Resources/Icon with ictool (offscreen, the system's own Liquid Glass) into
// docs/icon/<name>/, then lays the concepts side by side in docs/icon/concepts.png.
// Run from the repository root: swift scripts/icon-previews.swift
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Concepts in the order the sheet shows them, with their idea in two lines. Any other document is appended.
let captions: [(name: String, idea: [String], recommended: Bool)] = [
    ("Seam", ["A glass control standing on an edge;", "its refraction swaps the two fields"], false),
    ("Spine", ["The letter E: a lit edge with", "three levels reaching out of it"], false),
    ("Slip", ["A disc whose edge is cut off", "and slid upward"], true),
]

func run(_ tool: String, _ arguments: [String]) -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do { try process.run() } catch { fatalError("cannot run \(tool): \(error)") }
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        fatalError("\(tool) \(arguments.joined(separator: " ")) failed: \(String(decoding: output, as: UTF8.self))")
    }
    return String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

let developer = run("/usr/bin/xcode-select", ["-p"])
let ictool = URL(fileURLWithPath: developer).deletingLastPathComponent()
    .appendingPathComponent("Applications/Icon Composer.app/Contents/Executables/ictool").path

/// One rendered file: rendition, size in pixels, file suffix.
struct Rendition {
    let name: String
    let pixels: Int
    var suffix: String {
        let kebab = name.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1-$2", options: .regularExpression)
            .lowercased()
        return pixels == 1024 ? kebab : "\(kebab)-\(pixels)"
    }
}

let renditions: [Rendition] =
    [Rendition(name: "Default", pixels: 1024), Rendition(name: "Dark", pixels: 1024)]
    + ["TintedLight", "TintedDark", "ClearLight", "ClearDark"].map { Rendition(name: $0, pixels: 512) }
    + [64, 32, 16].map { Rendition(name: "Default", pixels: $0) }
    + [64, 32].map { Rendition(name: "Dark", pixels: $0) }

let fileManager = FileManager.default
let documents = (try fileManager.contentsOfDirectory(atPath: "Resources/Icon"))
    .filter { $0.hasSuffix(".icon") }
    .map { String($0.dropLast(5)) }
let known = captions.map(\.name)
let names = known.filter(documents.contains) + documents.filter { !known.contains($0) }.sorted()
guard !names.isEmpty else { fatalError("no .icon documents in Resources/Icon") }

func renderPath(_ name: String, _ rendition: Rendition) -> String {
    "docs/icon/\(name.lowercased())/\(name.lowercased())-\(rendition.suffix).png"
}

func image(_ path: String) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { fatalError("cannot read \(path)") }
    return image
}

func writePNG(_ picture: CGImage, to path: String) {
    guard let destination = CGImageDestinationCreateWithURL(
        URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { fatalError("cannot write \(path)") }
    CGImageDestinationAddImage(destination, picture, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("cannot write \(path)") }
}

let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!

/// ictool writes 16 bits per channel; 8 is plenty for a preview and halves the size kept in the repository.
func reduceTo8Bits(_ path: String) {
    let picture = image(path)
    guard picture.bitsPerComponent > 8,
        let context = CGContext(
            data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: displayP3, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return }
    context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
    guard let reduced = context.makeImage() else { fatalError("cannot reduce \(path)") }
    writePNG(reduced, to: path)
}

for name in names {
    try fileManager.createDirectory(atPath: "docs/icon/\(name.lowercased())", withIntermediateDirectories: true)
    for rendition in renditions {
        let path = renderPath(name, rendition)
        _ = run(
            ictool,
            [
                "Resources/Icon/\(name).icon", "--export-image", "--output-file", path,
                "--platform", "macOS", "--rendition", rendition.name, "--width", "\(rendition.pixels)",
                "--height", "\(rendition.pixels)", "--scale", "1", "--design-generation", "27",
            ])
        reduceTo8Bits(path)
    }
    print("rendered \(name)")
}

// MARK: - Contact sheet

func gray(_ white: CGFloat) -> CGColor { CGColor(gray: white, alpha: 1) }

let cell: CGFloat = 300
let gutter: CGFloat = 56
let labelColumn: CGFloat = 132
let margin: CGFloat = 64
let header: CGFloat = 150
let columnHeader: CGFloat = 116
let smallRow: CGFloat = 112
let largeRows = [("Default", Rendition(name: "Default", pixels: 1024)), ("Dark", Rendition(name: "Dark", pixels: 1024)),
    ("Tinted dark", Rendition(name: "TintedDark", pixels: 512))]
let columns = CGFloat(names.count)
let width = Int(margin * 2 + labelColumn + columns * cell + (columns - 1) * gutter)
let height = Int(header + columnHeader + CGFloat(largeRows.count) * (cell + gutter) + smallRow + margin)

guard let context = CGContext(
    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: displayP3,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
else { fatalError("cannot make a bitmap context") }
// Work top-down, like a page.
context.translateBy(x: 0, y: CGFloat(height))
context.scaleBy(x: 1, y: -1)
context.setFillColor(gray(0.925))
context.fill(CGRect(x: 0, y: 0, width: width, height: height))

func text(_ string: String, at point: CGPoint, size: CGFloat, weight: CTFontUIFontType = .system, color: CGColor) {
    let font = CTFontCreateUIFontForLanguage(weight, size, nil)!
    let attributed = NSAttributedString(
        string: string, attributes: [kCTFontAttributeName as NSAttributedString.Key: font,
            kCTForegroundColorAttributeName as NSAttributedString.Key: color])
    let line = CTLineCreateWithAttributedString(attributed)
    context.saveGState()
    context.textMatrix = .identity
    context.translateBy(x: point.x, y: point.y)
    context.scaleBy(x: 1, y: -1)
    context.textPosition = .zero
    CTLineDraw(line, context)
    context.restoreGState()
}

func draw(_ picture: CGImage, in rect: CGRect) {
    context.saveGState()
    context.translateBy(x: rect.minX, y: rect.maxY)
    context.scaleBy(x: 1, y: -1)
    context.interpolationQuality = .high
    context.draw(picture, in: CGRect(origin: .zero, size: rect.size))
    context.restoreGState()
}

text("Edgewise", at: CGPoint(x: margin, y: 84), size: 44, weight: .emphasizedSystem, color: gray(0.08))
text("App icon concepts · Icon Composer documents rendered with ictool, macOS, design generation 27",
    at: CGPoint(x: margin, y: 120), size: 19, color: gray(0.42))

let left = margin + labelColumn
for (index, name) in names.enumerated() {
    let x = left + CGFloat(index) * (cell + gutter)
    let caption = captions.first { $0.name == name }
    text(name, at: CGPoint(x: x, y: header + 34), size: 28, weight: .emphasizedSystem, color: gray(0.08))
    if caption?.recommended == true {
        let ember = CGColor(colorSpace: displayP3, components: [0.94, 0.33, 0.16, 1])!
        text("RECOMMENDED", at: CGPoint(x: x + 80, y: header + 32), size: 12.5, weight: .emphasizedSystem, color: ember)
    }
    for (line, words) in (caption?.idea ?? []).enumerated() {
        text(words, at: CGPoint(x: x, y: header + 62 + CGFloat(line) * 20), size: 15, color: gray(0.42))
    }
}

var y = header + columnHeader
for (label, rendition) in largeRows {
    text(label, at: CGPoint(x: margin, y: y + cell / 2 + 7), size: 18, color: gray(0.35))
    for (index, name) in names.enumerated() {
        let x = left + CGFloat(index) * (cell + gutter)
        draw(image(renderPath(name, rendition)), in: CGRect(x: x, y: y, width: cell, height: cell))
    }
    y += cell + gutter
}

// Small sizes at their native pixel size, on a light and a dark ground, as they appear in lists and the Dock.
text("64 · 32 px", at: CGPoint(x: margin, y: y + 62), size: 18, color: gray(0.35))
for (index, name) in names.enumerated() {
    let x = left + CGFloat(index) * (cell + gutter)
    let half = (cell - 12) / 2
    for (offset, ground, variant) in [(CGFloat(0), gray(0.985), "Default"), (half + 12, gray(0.13), "Dark")] {
        let tile = CGRect(x: x + offset, y: y, width: half, height: 112)
        context.setFillColor(ground)
        context.addPath(CGPath(roundedRect: tile, cornerWidth: 18, cornerHeight: 18, transform: nil))
        context.fillPath()
        let big = image(renderPath(name, Rendition(name: variant, pixels: 64)))
        let small = image(renderPath(name, Rendition(name: variant, pixels: 32)))
        let start = tile.minX + (half - 64 - 24 - 32) / 2
        draw(big, in: CGRect(x: start, y: tile.midY - 32, width: 64, height: 64))
        draw(small, in: CGRect(x: start + 64 + 24, y: tile.midY - 16, width: 32, height: 32))
    }
}

guard let sheet = context.makeImage() else { fatalError("cannot make the contact sheet") }
writePNG(sheet, to: "docs/icon/concepts.png")
print("wrote docs/icon/concepts.png (\(width)×\(height))")
