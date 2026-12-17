import AppKit
import EdgewiseCore
import SwiftUI

/// The HUD's type styles: compact, for a small island. Widths are measured with the same fonts, so a content can
/// size itself (and the island) before SwiftUI lays it out.
enum HUDType {
    /// A level's value: "62", "1 200".
    case number
    /// Small words: the level's caption (the output's name, "Brightness"), "nits".
    case unit
    case title
    case artist
    /// The song's elapsed and remaining time.
    case time
    /// The skip count: "+20 s".
    case count
    /// The strip's label.
    case label
    case toast
    case detail
    /// The XDR mark.
    case mark

    private var spec: (size: CGFloat, weight: NSFont.Weight, tabular: Bool, tracking: CGFloat) {
        switch self {
        case .number: (18, .semibold, true, -0.2)
        case .unit: (12, .medium, false, 0)
        case .title: (15, .semibold, false, -0.15)
        case .artist: (13, .medium, false, 0)
        case .time: (10.5, .semibold, true, 0)
        case .count: (11.5, .bold, true, 0)
        case .label: (12.5, .semibold, false, 0)
        case .toast: (14, .semibold, false, 0)
        case .detail: (11.5, .medium, false, 0)
        case .mark: (9, .bold, false, 0.6)
        }
    }

    var size: CGFloat { spec.size }
    var tracking: CGFloat { spec.tracking }

    var font: Font {
        let font = Font.system(size: spec.size, weight: Font.Weight(spec.weight))
        return spec.tabular ? font.monospacedDigit() : font
    }

    private var nsFont: NSFont {
        spec.tabular
            ? NSFont.monospacedDigitSystemFont(ofSize: spec.size, weight: spec.weight)
            : NSFont.systemFont(ofSize: spec.size, weight: spec.weight)
    }

    /// The width of `text` in this style, rounded up to whole points.
    func width(_ text: String) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [.font: nsFont, .kern: spec.tracking]
        return NSAttributedString(string: text, attributes: attributes).size().width.rounded(.up)
    }
}

extension Font.Weight {
    init(_ weight: NSFont.Weight) {
        switch weight {
        case .bold: self = .bold
        case .semibold: self = .semibold
        case .medium: self = .medium
        default: self = .regular
        }
    }
}

extension Text {
    func hud(_ style: HUDType) -> some View {
        font(style.font).tracking(style.tracking)
    }
}

/// The HUD's few colours: white light on dark glass, the boost's gold, and amber for what could not be done.
enum HUDColor {
    static let gold = Color(red: 1, green: 0.757, blue: 0.369)
    static let goldText = Color(red: 1, green: 0.863, blue: 0.596)
    static let goldLight = Color(red: 1, green: 0.89, blue: 0.604)
    static let goldDeep = Color(red: 1, green: 0.749, blue: 0.353)
    static let caution = Color(red: 1, green: 0.72, blue: 0.42)

    // A level's light (`LevelPalette`): from the deep end of the fill, through its middle, to the white-hot tip, and
    // the glow it throws into the glass.
    // Sound is a soft blue, not a saturated one (the owner: "blue, but not too blue").
    static let soundDeep = Color(red: 0.44, green: 0.55, blue: 0.96)
    static let soundMid = Color(red: 0.58, green: 0.77, blue: 1)
    static let soundTip = Color(red: 0.9, green: 0.96, blue: 1)
    static let soundGlow = Color(red: 0.5, green: 0.67, blue: 1)
    static let sunDeep = Color(red: 1, green: 0.5, blue: 0.14)
    static let sunMid = Color(red: 1, green: 0.76, blue: 0.3)
    static let sunTip = Color(red: 1, green: 0.96, blue: 0.84)
    static let sunGlow = Color(red: 1, green: 0.66, blue: 0.22)
    /// The XDR boost: the same light, burning.
    static let flameDeep = Color(red: 1, green: 0.28, blue: 0.08)
    static let flameMid = Color(red: 1, green: 0.58, blue: 0.14)
    static let flameTip = Color(red: 1, green: 0.93, blue: 0.7)
    static let flameGlow = Color(red: 1, green: 0.42, blue: 0.1)
}

/// App icons by bundle identifier, drawn once each into a bitmap of the size the HUD shows them at.
@MainActor enum HUDIcons {
    private static var icons: [String: CGImage] = [:]

    /// `bundleID`'s icon, `points` wide, at 2× (3× would not be sharper at these sizes).
    static func app(_ bundleID: String, points: CGFloat) -> CGImage? {
        let key = "\(bundleID)@\(Int(points))"
        if let kept = icons[key] { return kept }
        let workspace = NSWorkspace.shared
        let icon =
            workspace.urlForApplication(withBundleIdentifier: bundleID).map { workspace.icon(forFile: $0.path) }
            ?? workspace.icon(for: .applicationBundle)
        // Drawn into a plain 8-bit sRGB bitmap: an icon's own representation may be wide-gamut or extended range,
        // which would change how everything drawn with it is rendered.
        let pixels = Int(points * 2)
        var image: CGImage?
        if let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            icon.draw(in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
            NSGraphicsContext.restoreGraphicsState()
            image = context.makeImage()
        }
        if icons.count > 64 { icons.removeAll() }
        icons[key] = image
        return image
    }
}

/// An app's icon at `points`, or nothing when there is none.
struct HUDAppIcon: View {
    let bundleID: String
    let points: CGFloat

    var body: some View {
        if let image = HUDIcons.app(bundleID, points: points) {
            Image(decorative: image, scale: 2).resizable().interpolation(.high).frame(width: points, height: points)
        }
    }
}

extension DeviceLabel {
    /// The output's kind as a glyph.
    var symbol: String {
        switch kind {
        case .speakers: "laptopcomputer"
        case .airPods:
            name.localizedCaseInsensitiveContains("max")
                ? "airpodsmax" : name.localizedCaseInsensitiveContains("pro") ? "airpodspro" : "airpods"
        case .headphones: "headphones"
        case .display: "display"
        case .external: "hifispeaker.fill"
        case nil: "speaker.wave.2.fill"
        }
    }
}

/// Numbers as the HUD writes them.
enum HUDFormat {
    /// "1 200": thousands apart by a thin space, as in the mockup.
    static func nits(_ value: Double) -> String {
        let whole = Int(value.rounded())
        guard whole >= 1000 else { return "\(whole)" }
        let rest = whole % 1000
        return "\(whole / 1000)\u{2009}\(rest < 10 ? "00" : rest < 100 ? "0" : "")\(rest)"
    }

    /// "1:07", or "1:02:05" past an hour.
    static func clock(_ seconds: Double) -> String {
        let total = max(Int(seconds.rounded(.down)), 0)
        let hours = total / 3600
        let minutes = total / 60 % 60
        let secs = total % 60
        let padded = secs < 10 ? "0\(secs)" : "\(secs)"
        if hours > 0 { return "\(hours):\(minutes < 10 ? "0" : "")\(minutes):\(padded)" }
        return "\(minutes):\(padded)"
    }

    /// "+20 s", "−10 s".
    static func skip(_ total: Double) -> String {
        let whole = Int(abs(total).rounded())
        return "\(total < 0 ? "\u{2212}" : "+")\(whole) s"
    }
}
