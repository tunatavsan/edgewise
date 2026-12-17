import AppKit
import EdgewiseCore
import SwiftUI

/// Edgewise's settings; SwiftUI has a `Settings` scene of its own, so files that import both use this name.
typealias EdgewiseSettings = EdgewiseCore.Settings

/// The design system. One window about one object, the trackpad, shown like a precision instrument on a quiet
/// graphite ground: neutral everywhere, colour only where it means what a zone does. Every view takes its spacing,
/// radii, type, colour and motion from here. `docs/DESIGN.md` explains the choices.
enum Theme {
    /// An 8-point scale with one half step. Tight inside a group, generous between groups.
    enum Space {
        static let half: CGFloat = 4
        static let one: CGFloat = 8
        static let oneAndHalf: CGFloat = 12
        static let two: CGFloat = 16
        static let three: CGFloat = 24
        static let four: CGFloat = 32
        static let six: CGFloat = 48
        static let eight: CGFloat = 64
    }

    /// Corner radii. A shape nested in another takes the outer radius minus the inset between them.
    enum Radius {
        static let chip: CGFloat = 6
        static let control: CGFloat = 8
        static let tile: CGFloat = 12
        static let card: CGFloat = 16
        static let panel: CGFloat = 24
    }

    /// One family (SF Pro), a tight ramp, tabular digits wherever a number changes.
    enum Typeface {
        /// The calibration instruction: the one large line in the app.
        static let instruction = Font.system(size: 28, weight: .semibold)
        static let display = Font.system(size: 24, weight: .semibold)
        static let title = Font.system(size: 17, weight: .semibold)
        static let body = Font.system(size: 13)
        static let bodyStrong = Font.system(size: 13, weight: .semibold)
        static let label = Font.system(size: 12, weight: .medium)
        static let caption = Font.system(size: 11)
        static let captionStrong = Font.system(size: 11, weight: .semibold)
        static let tile = Font.system(size: 11, weight: .medium)
        static let readout = Font.system(size: 13, weight: .medium).monospacedDigit()
        static let readoutSmall = Font.system(size: 11, weight: .medium).monospacedDigit()
        static let readoutLarge = Font.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit()
    }

    /// Sizes of the fixed parts.
    enum Metrics {
        /// The window's content at first launch, and the smallest it may get.
        static let window = CGSize(width: 1120, height: 760)
        static let windowMinimum = CGSize(width: 900, height: 620)
        /// The unified toolbar's height on macOS 26 (title bar included).
        static let toolbar: CGFloat = 52
        static let inspectorWidth: CGFloat = 348
        static let settingsWidth: CGFloat = 580
        /// The trackpad's real proportions when no trackpad is known.
        static let fallbackSurface = Surface.macBookPro14
        /// Corner radius of a MacBook trackpad's glass, millimetres.
        static let padCornerMillimetres: CGFloat = 5.5
    }
}

// MARK: - Colour

extension NSColor {
    static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }

    /// A separator or fill that grows firmer under Increase Contrast (`contrast` times the alpha).
    static func structural(light: CGFloat, dark: CGFloat, contrast: CGFloat = 2.5) -> NSColor {
        NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [
                .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
            ])
            switch match {
            case .darkAqua: return NSColor(white: 1, alpha: dark)
            case .accessibilityHighContrastDarkAqua: return NSColor(white: 1, alpha: min(1, dark * contrast))
            case .accessibilityHighContrastAqua: return NSColor(white: 0, alpha: min(1, light * contrast))
            default: return NSColor(white: 0, alpha: light)
            }
        }
    }

    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

extension Color {
    /// A colour with its own light and dark values, resolved against the view's appearance.
    init(light: NSColor, dark: NSColor) {
        self.init(nsColor: .dynamic(light: light, dark: dark))
    }

    init(light: UInt32, dark: UInt32) {
        self.init(light: NSColor(hex: light), dark: NSColor(hex: dark))
    }
}

/// The neutral layers. Graphite, cool by a hair, never pure black or white.
enum Ground {
    /// The canvas the trackpad sits on.
    static let canvas = Color(light: 0xE8E9EC, dark: 0x131416)
    /// The lit centre of the canvas, behind the trackpad (a studio sweep, not a gradient for its own sake).
    static let spotlight = Color(light: 0xF7F7F9, dark: 0x23252A)
    /// A raised layer: tiles, wells, rows.
    static let raised = Color(nsColor: .structural(light: 0.045, dark: 0.055, contrast: 1.6))
    static let raisedHover = Color(nsColor: .structural(light: 0.075, dark: 0.09, contrast: 1.6))
    /// Separators and rims; under Increase Contrast they become real lines.
    static let hairline = Color(nsColor: .structural(light: 0.09, dark: 0.09, contrast: 3.5))
    static let track = Color(nsColor: .structural(light: 0.1, dark: 0.12, contrast: 2.5))
}

/// Status colours: what is fine, what needs a look, what is wrong.
enum Signal {
    static let positive = Color(light: 0x1E8E4E, dark: 0x3DD47A)
    static let caution = Color(light: 0xB25E00, dark: 0xFFA43A)
    static let critical = Color(light: 0xC92A2A, dark: 0xFF6259)
}

/// What kind of thing a zone or an action does. Its hue is the only colour a zone ever shows, so the same hue means
/// the same thing on the trackpad, in the inspector, in the action tiles and in calibration. Each has a deeper value
/// for light mode (contrast on silver) and a brighter one for dark (contrast on graphite).
enum ActionCategory: CaseIterable, Hashable, Sendable {
    case sound, light, media, switching, system, none

    var nsTint: NSColor {
        switch self {
        case .sound: .dynamic(light: NSColor(hex: 0x0A6CDB), dark: NSColor(hex: 0x4DA3FF))
        case .light: .dynamic(light: NSColor(hex: 0xC27C00), dark: NSColor(hex: 0xFFC247))
        case .media: .dynamic(light: NSColor(hex: 0xD4245A), dark: NSColor(hex: 0xFF5F8C))
        case .switching: .dynamic(light: NSColor(hex: 0x078C80), dark: NSColor(hex: 0x38D6C4))
        case .system: .dynamic(light: NSColor(hex: 0x5A46DF), dark: NSColor(hex: 0xA392FF))
        case .none: .dynamic(light: NSColor(hex: 0x8B8D94), dark: NSColor(hex: 0x8E9097))
        }
    }

    var tint: Color { Color(nsColor: nsTint) }

    var title: String {
        switch self {
        case .sound: "Sound"
        case .light: "Light"
        case .media: "Media"
        case .switching: "Switching"
        case .system: "System"
        case .none: "Off"
        }
    }
}

// MARK: - Motion

/// Motion says what changed and gets out of the way: springs that keep their velocity when retargeted, and plain
/// fades when Reduce Motion is on.
enum Motion {
    /// A zone being selected, the inspector arriving, a mode changing.
    static let select = Animation.spring(duration: 0.34, bounce: 0.16)
    /// Toggled states, hover, values moving.
    static let quick = Animation.snappy(duration: 0.2)
    /// A level following the engine.
    static let level = Animation.smooth(duration: 0.18)
    /// Fingers in the live drawing, seconds.
    static let fingerAppear: Double = 0.1
    static let fingerFade: Double = 0.28
    static let fingerTrail: Double = 0.14
    /// A zone's light after the finger leaves it, seconds.
    static let zoneFade: Double = 0.35

    static func adaptive(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.15) : animation
    }
}

// MARK: - Environment

extension EnvironmentValues {
    /// Rendering for a PNG snapshot, offscreen: Liquid Glass and window chrome cannot be captured there, so surfaces
    /// draw a flat stand-in of the same shape and weight.
    @Entry var isSnapshot = false
}

// MARK: - Materials

extension View {
    /// Liquid Glass for a floating layer (the inspector, floating controls). Under Reduce Transparency the system
    /// glass turns opaque by itself. Offscreen snapshots get a flat stand-in with the same shape.
    func edgewiseGlass<S: InsettableShape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: shape, tint: tint, interactive: interactive))
    }

    /// A quiet raised well: a tile, a row of numbers, a field.
    func well<S: InsettableShape>(in shape: S, hover: Bool = false) -> some View {
        background(shape.fill(hover ? Ground.raisedHover : Ground.raised))
            .overlay(shape.strokeBorder(Ground.hairline, lineWidth: 0.5))
    }
}

private struct GlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    let tint: Color?
    let interactive: Bool
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if isSnapshot {
            // What regular glass over the graphite canvas reads as: a lighter, slightly translucent pane with a lit
            // rim and a soft shadow.
            content
                .background(shape.fill(colorScheme == .dark ? Color(white: 0.17).opacity(0.92) : Color.white.opacity(0.78)))
                .background(shape.fill((tint ?? .clear).opacity(0.2)))
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(colorScheme == .dark ? 0.16 : 0.9), .white.opacity(colorScheme == .dark ? 0.04 : 0.4)],
                            startPoint: .top, endPoint: .bottom),
                        lineWidth: 1))
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.1), radius: 18, y: 8)
        } else {
            content.glassEffect(glass, in: shape)
        }
    }

    private var glass: Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint.opacity(0.3)) }
        if interactive { glass = glass.interactive() }
        return glass
    }
}

// MARK: - Formatting

enum Format {
    static func millimetres(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1))) + " mm"
    }

    static func percent(_ share: Double) -> String {
        "\(Int((share * 100).rounded())) %"
    }

    static func seconds(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1))) + " s"
    }

    static func milliseconds(_ value: Double) -> String {
        "\(Int(value.rounded())) ms"
    }

    static func size(_ surface: Surface) -> String {
        let width = surface.widthMillimetres.formatted(.number.precision(.fractionLength(1)))
        let height = surface.heightMillimetres.formatted(.number.precision(.fractionLength(1)))
        return "\(width) × \(height) mm"
    }

    static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if seconds < 86_400 { return "\(Int(seconds / 3600)) h ago" }
        let days = Int(seconds / 86_400)
        return days == 1 ? "yesterday" : "\(days) days ago"
    }
}
