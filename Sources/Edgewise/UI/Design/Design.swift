import AppKit
import EdgewiseCore
import SwiftUI

/// Edgewise's settings; SwiftUI has a `Settings` scene of its own, so files that import both use this name.
typealias EdgewiseSettings = EdgewiseCore.Settings

/// Edgewise's design tokens. Every surface takes its spacing, radii, type, colour and motion from here, so the window,
/// the menu bar panel and the trackpad drawing read as one app.
enum Design {
    /// A 4-point grid. Tight inside a group, generous between groups.
    enum Space {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
        static let xxxl: CGFloat = 48
    }

    /// Corner radii, smallest to largest. Nested shapes use the outer radius minus the inset between them.
    enum Radius {
        static let badge: CGFloat = 5
        static let control: CGFloat = 8
        static let group: CGFloat = 12
        static let card: CGFloat = 16
        static let panel: CGFloat = 22
    }

    /// The type ramp: system text styles only, one family, small steps (product UI, not a poster).
    enum Typeface {
        static let pageTitle = Font.system(size: 24, weight: .bold)
        static let pageSubtitle = Font.system(size: 13)
        static let groupTitle = Font.system(size: 13, weight: .semibold)
        static let rowTitle = Font.system(size: 13)
        static let rowDetail = Font.system(size: 11)
        static let caption = Font.system(size: 11)
        static let captionStrong = Font.system(size: 11, weight: .semibold)
        static let badge = Font.system(size: 10, weight: .semibold)
        static let tile = Font.system(size: 11, weight: .medium)
        static let readout = Font.system(size: 13, weight: .medium).monospacedDigit()
        static let readoutLarge = Font.system(size: 20, weight: .semibold).monospacedDigit()
        static let panelTitle = Font.system(size: 15, weight: .semibold)
    }

    /// Size of the fixed surfaces.
    enum Metrics {
        static let mainWindow = CGSize(width: 1080, height: 720)
        static let mainWindowMinimum = CGSize(width: 940, height: 620)
        static let sidebarWidth: CGFloat = 214
        static let pageMaxWidth: CGFloat = 760
        static let menuPanelWidth: CGFloat = 330
        static let inspectorWidth: CGFloat = 300
    }
}

// MARK: - Colour

extension Color {
    /// A colour with its own light and dark values, resolved against the view's appearance.
    init(light: NSColor, dark: NSColor) {
        self.init(nsColor: .dynamic(light: light, dark: dark))
    }
}

/// The zone tints as AppKit colours, for layers drawn outside SwiftUI (the live fingers, the menu bar icon).
enum Tints {
    static let volume = NSColor.dynamic(light: NSColor(hex: 0x0A72E8), dark: NSColor(hex: 0x4FA6FF))
    static let brightness = NSColor.dynamic(light: NSColor(hex: 0xD98A00), dark: NSColor(hex: 0xFFC53D))
    static let media = NSColor.dynamic(light: NSColor(hex: 0xD92B63), dark: NSColor(hex: 0xFF6492))
    static let navigation = NSColor.dynamic(light: NSColor(hex: 0x0B9488), dark: NSColor(hex: 0x3FD8C6))
    static let system = NSColor.dynamic(light: NSColor(hex: 0x5B4FE0), dark: NSColor(hex: 0x9B8CFF))
    static let neutral = NSColor.dynamic(light: NSColor(hex: 0x8A8A90), dark: NSColor(hex: 0x8E8E95))
    static let finger = NSColor.dynamic(light: NSColor(hex: 0x3A3C44), dark: NSColor(white: 1, alpha: 1))
}

extension NSColor {
    static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }

    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// Colours by meaning. Zone tints say what a zone does, so the same hue means the same thing in the drawing, the
/// menu, the legend and the gesture log. Each has a darker light-mode value for contrast on white and a brighter
/// dark-mode value for contrast on graphite.
enum Palette {
    static let volume = Color(nsColor: Tints.volume)
    static let brightness = Color(nsColor: Tints.brightness)
    static let media = Color(nsColor: Tints.media)
    static let navigation = Color(nsColor: Tints.navigation)
    static let system = Color(nsColor: Tints.system)
    static let neutral = Color(nsColor: Tints.neutral)

    static let positive = Color(light: NSColor(hex: 0x1F9D55), dark: NSColor(hex: 0x3DD47A))
    static let caution = Color(light: NSColor(hex: 0xC76A00), dark: NSColor(hex: 0xFFA43A))
    static let critical = Color(light: NSColor(hex: 0xD0312D), dark: NSColor(hex: 0xFF6259))

    /// A settings group's fill and hairline, one step off the window background.
    static let groupFill = Color(light: NSColor(white: 0, alpha: 0.032), dark: NSColor(white: 1, alpha: 0.045))
    static let groupStroke = Color(light: NSColor(white: 0, alpha: 0.06), dark: NSColor(white: 1, alpha: 0.07))
    static let separator = Color(light: NSColor(white: 0, alpha: 0.08), dark: NSColor(white: 1, alpha: 0.08))
    static let track = Color(light: NSColor(white: 0, alpha: 0.08), dark: NSColor(white: 1, alpha: 0.1))
    static let hover = Color(light: NSColor(white: 0, alpha: 0.05), dark: NSColor(white: 1, alpha: 0.07))

    /// The trackpad surface: brushed aluminium in light, graphite glass in dark.
    static let padTop = Color(light: NSColor(hex: 0xF4F5F7), dark: NSColor(hex: 0x2E3036))
    static let padBottom = Color(light: NSColor(hex: 0xE3E5EA), dark: NSColor(hex: 0x222328))
    static let padStroke = Color(light: NSColor(white: 0, alpha: 0.09), dark: NSColor(white: 1, alpha: 0.1))
    static let padHighlight = Color(light: NSColor(white: 1, alpha: 0.9), dark: NSColor(white: 1, alpha: 0.07))
    static let padShadow = Color(light: NSColor(white: 0, alpha: 0.12), dark: NSColor(white: 0, alpha: 0.5))

    /// The window's own background, so a snapshot paints what the window paints.
    static let window = Color(nsColor: .windowBackgroundColor)
}

// MARK: - Motion

/// Motion says what changed and gets out of the way: short springs that keep their velocity when retargeted, and
/// fades instead of movement when Reduce Motion is on.
enum Motion {
    /// Selections, toggled states, values moving.
    static let quick = Animation.snappy(duration: 0.22)
    /// A zone being selected, a card arriving.
    static let select = Animation.spring(duration: 0.3, bounce: 0.18)
    /// A live level following the engine.
    static let level = Animation.smooth(duration: 0.18)
    /// The menu bar panel: perceptual duration and bounce for its Core Animation spring.
    static let panelDuration: Double = 0.34
    static let panelBounce: Double = 0.2
    static let panelCloseDuration: Double = 0.14
    /// Fingers in the live drawing, seconds.
    static let fingerAppear: Double = 0.12
    static let fingerFade: Double = 0.24
    static let fingerTrail: Double = 0.16

    static func adaptive(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.15) : animation
    }
}

// MARK: - Environment

extension EnvironmentValues {
    /// Rendering for a PNG snapshot, offscreen: Liquid Glass and window materials cannot be captured there, so
    /// surfaces draw their flat stand-in instead.
    @Entry var isSnapshot = false
}

// MARK: - Materials

extension View {
    /// Liquid Glass for a floating control surface. Offscreen snapshots get a flat stand-in with the same shape.
    func edgewiseGlass<S: InsettableShape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: shape, tint: tint, interactive: interactive))
    }

    /// The fill and hairline of a settings group.
    func groupSurface(radius: CGFloat = Design.Radius.group) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Palette.groupFill))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Palette.groupStroke, lineWidth: 1))
    }
}

private struct GlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    let tint: Color?
    let interactive: Bool
    @Environment(\.isSnapshot) private var isSnapshot

    func body(content: Content) -> some View {
        if isSnapshot {
            content
                .background(shape.fill(.background.secondary))
                .background(shape.fill((tint ?? .clear).opacity(0.18)))
                .overlay(shape.strokeBorder(Palette.groupStroke, lineWidth: 1))
                .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
        } else {
            content.glassEffect(glass, in: shape)
        }
    }

    private var glass: Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint.opacity(0.35)) }
        if interactive { glass = glass.interactive() }
        return glass
    }
}
