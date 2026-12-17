import CoreGraphics
import Foundation

/// How far a dock that replaces the system's reaches up from the bottom of the screen while it shows, for the HUD's
/// island to stand above it.
///
/// Magic Dock keeps one window along the bottom whether its dock shows or not: about 200 pt tall while hidden (where
/// the pointer wakes it) and grown to about 640 pt while it shows (room for magnified icons and panels). Neither size is
/// the dock's own height, so the window only says whether it shows; how tall the dock is comes from its icon size.
/// Measured on a 1800 × 1169 pt screen: hidden 198 pt, shown 640 pt; the dock's top stood about 88 pt above the bottom
/// with 64.6 pt icons.
public enum ReplacementDock {
    /// The settings domain Magic Dock keeps its dock's settings in.
    public static let magicDockDomain = "lo.cafe.MagicDock"
    public static let magicDockOwner = "Magic Dock"

    /// The dock's chrome around its icons: padding above and below them and its gap from the screen's bottom.
    static let chrome: CGFloat = 24
    /// Without readable settings: a dock of 64 pt icons.
    public static let fallbackIcon: CGFloat = 64

    /// Whether the window says the dock shows: it has grown past half again its height at rest (the smallest seen), or
    /// past a third of the screen.
    public static func shows(windowHeight: CGFloat, restHeight: CGFloat, screenHeight: CGFloat) -> Bool {
        guard windowHeight > 0, screenHeight > 0 else { return false }
        return windowHeight >= screenHeight / 3 || (restHeight > 0 && windowHeight >= restHeight * 1.5)
    }

    /// How far the dock reaches up while it shows, for icons of `iconSize` points.
    public static func reach(iconSize: CGFloat?) -> CGFloat {
        let icon = min(max(iconSize ?? fallbackIcon, 24), 136)
        return (icon + chrome).rounded()
    }

    /// The parts of Magic Dock's settings the HUD needs: the icon size, whether the dock is along the bottom, and
    /// whether it hides itself. `dockSettings` is the JSON text it stores; nil when it cannot be read.
    public struct Settings: Equatable, Sendable {
        public var iconSize: CGFloat?
        public var bottom: Bool
        public var hides: Bool

        public init(iconSize: CGFloat?, bottom: Bool, hides: Bool) {
            self.iconSize = iconSize
            self.bottom = bottom
            self.hides = hides
        }

        public init?(dockSettings: String) {
            guard let data = dockSettings.data(using: .utf8),
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return nil }
            iconSize = (object["iconSize"] as? NSNumber).map { CGFloat($0.doubleValue) }
            bottom = (object["dockPosition"] as? String ?? "bottom") == "bottom"
            hides = object["autoHides"] as? Bool ?? true
        }
    }
}
