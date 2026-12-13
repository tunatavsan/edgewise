import AppKit
import KenarCore
import SwiftUI

/// Colours: two semantic accents (volume and brightness) on top of the system tint. Every use also carries an
/// icon or a label, so colour is never the only cue.
enum Theme {
    static let volume = Color(light: 0x0A7AF5, dark: 0x47A6FF)
    static let brightness = Color(light: 0xD98A00, dark: 0xFFC247)
    static let palm = Color(light: 0xE0661A, dark: 0xFF8A3D)

    static func accent(_ action: EdgeAction) -> Color {
        switch action {
        case .volume: volume
        case .brightness: brightness
        case .off: .gray
        }
    }

    /// Radii of the window's surfaces: the panes, the groups inside them and the trackpad drawing.
    enum Radius {
        static let pane: CGFloat = 18
        static let card: CGFloat = 20
        static let plate: CGFloat = 14
    }
}

/// The type scale. System fonts only: SF for text, SF Rounded for the big numerals.
enum Typo {
    static let title = Font.system(size: 28, weight: .semibold)
    static let section = Font.system(size: 13, weight: .semibold)
    static let row = Font.system(size: 14)
    static let rowStrong = Font.system(size: 14, weight: .medium)
    static let caption = Font.system(size: 12)
    static let value = Font.system(size: 14).monospacedDigit()
    static func numeral(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .rounded).monospacedDigit() }
}

/// Springs are critically damped (no bounce): premium, not playful.
enum Motion {
    static let snappy = Animation.spring(response: 0.30, dampingFraction: 0.98)
    static let smooth = Animation.spring(response: 0.45, dampingFraction: 0.98)
    static let gentle = Animation.spring(response: 0.65, dampingFraction: 0.98)
    static let page = Animation.easeOut(duration: 0.18)
    static let live = Animation.interactiveSpring(response: 0.18, dampingFraction: 1)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }

    /// A colour that follows the window's appearance.
    init(light: UInt32, dark: UInt32) {
        self.init(
            nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let hex = isDark ? dark : light
                return NSColor(
                    srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
            })
    }
}

extension EdgeAction {
    var label: String {
        switch self {
        case .volume: "Volume"
        case .brightness: "Brightness"
        case .off: "Off"
        }
    }

    var symbol: String {
        switch self {
        case .volume: "speaker.wave.2.fill"
        case .brightness: "sun.max.fill"
        case .off: "nosign"
        }
    }
}
