import AppKit
import EdgewiseCore
import SwiftUI

/// What kind of thing an action or a zone does; decides its tint everywhere.
enum ActionCategory: CaseIterable {
    case volume, brightness, media, navigation, system, none

    var tint: Color {
        switch self {
        case .volume: Palette.volume
        case .brightness: Palette.brightness
        case .media: Palette.media
        case .navigation: Palette.navigation
        case .system: Palette.system
        case .none: Palette.neutral
        }
    }

    var nsTint: NSColor {
        switch self {
        case .volume: Tints.volume
        case .brightness: Tints.brightness
        case .media: Tints.media
        case .navigation: Tints.navigation
        case .system: Tints.system
        case .none: Tints.neutral
        }
    }

    var title: String {
        switch self {
        case .volume: "Volume"
        case .brightness: "Brightness"
        case .media: "Media"
        case .navigation: "Switching"
        case .system: "System"
        case .none: "Off"
        }
    }
}

/// How the UI names and draws an action. `Action.title` and `Action.symbol` are the contract's words; these add the
/// skip length and the chosen app so a tile can say "Back 10 s" or "Open Notes".
@MainActor enum ActionStyle {
    static func category(_ action: Action) -> ActionCategory {
        switch action {
        case .none: .none
        case .muteToggle: .volume
        case .playPause, .nextTrack, .previousTrack, .skipForward, .skipBackward: .media
        default: .system
        }
    }

    static func symbol(_ action: Action, skipSeconds: Double) -> String {
        let seconds = Int(skipSeconds.rounded())
        let skippable = MediaSettings.skipChoices.contains(Double(seconds))
        switch action {
        case .skipBackward: return skippable ? "gobackward.\(seconds)" : "gobackward"
        case .skipForward: return skippable ? "goforward.\(seconds)" : "goforward"
        default: return action.symbol
        }
    }

    /// A short label for a tile: a few words at most.
    static func shortTitle(_ action: Action, skipSeconds: Double) -> String {
        let seconds = Int(skipSeconds.rounded())
        switch action {
        case .none: return "Nothing"
        case .playPause: return "Play · Pause"
        case .nextTrack: return "Next"
        case .previousTrack: return "Previous"
        case .skipForward: return "Forward \(seconds) s"
        case .skipBackward: return "Back \(seconds) s"
        case .muteToggle: return "Mute"
        case .openApp(let bundleID): return AppLookup.name(for: bundleID) ?? "Open app"
        case .runShortcut(let name): return name
        case .keyboardShortcut(let combo): return combo.display
        default: return action.title
        }
    }

    /// The full name for a picker or the inspector.
    static func title(_ action: Action, skipSeconds: Double) -> String {
        let seconds = Int(skipSeconds.rounded())
        switch action {
        case .skipForward: return "Skip forward \(seconds) s"
        case .skipBackward: return "Skip back \(seconds) s"
        case .openApp(let bundleID): return "Open \(AppLookup.name(for: bundleID) ?? "an app")"
        default: return action.title
        }
    }

    /// The app's own icon for an Open app action; nil for everything else.
    static func appIcon(_ action: Action) -> NSImage? {
        if case .openApp(let bundleID) = action { return AppLookup.icon(for: bundleID) }
        return nil
    }
}

/// Names and icons of installed apps, by bundle identifier. Looked up once and kept: Launch Services is not free and
/// the drawing asks on every redraw.
@MainActor enum AppLookup {
    private static var names: [String: String?] = [:]
    private static var icons: [String: NSImage?] = [:]

    static func url(for bundleID: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    static func name(for bundleID: String) -> String? {
        if let cached = names[bundleID] { return cached }
        let name = url(for: bundleID).map { FileManager.default.displayName(atPath: $0.path) }
            .map { $0.hasSuffix(".app") ? String($0.dropLast(4)) : $0 }
        names[bundleID] = name
        return name
    }

    static func icon(for bundleID: String) -> NSImage? {
        if let cached = icons[bundleID] { return cached }
        let icon = url(for: bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
        icons[bundleID] = icon
        return icon
    }
}

extension EdgeAction {
    var category: ActionCategory {
        switch self {
        case .volume: .volume
        case .brightness: .brightness
        case .off: .none
        }
    }

    var symbol: String {
        switch self {
        case .volume: "speaker.wave.2.fill"
        case .brightness: "sun.max.fill"
        case .off: "minus"
        }
    }

    var title: String {
        switch self {
        case .volume: "Volume"
        case .brightness: "Brightness"
        case .off: "Off"
        }
    }
}

extension TopMode {
    var title: String {
        switch self {
        case .appSwitcher: "App switcher"
        case .tabs: "Tabs"
        case .off: "Off"
        }
    }

    var symbol: String {
        switch self {
        case .appSwitcher: "macwindow.on.rectangle"
        case .tabs: "rectangle.split.3x1"
        case .off: "minus"
        }
    }

    var explanation: String {
        switch self {
        case .appSwitcher: "Rest a finger on the top edge until it ticks, then slide sideways through your open apps. Lift to switch."
        case .tabs: "Rest a finger on the top edge until it ticks, then slide sideways through the tabs of the front app."
        case .off: "The top edge does nothing."
        }
    }
}

extension EdgewiseCore.Edge {
    var title: String { self == .left ? "Left edge" : "Right edge" }
}

extension Corner {
    var title: String { self == .topLeft ? "Top-left corner" : "Top-right corner" }
    var trigger: Trigger { self == .topLeft ? .topLeftDoubleTap : .topRightDoubleTap }
}

extension BottomZone {
    var trigger: Trigger {
        switch self {
        case .left: .bottomLeftTap
        case .middle: .bottomMiddleTap
        case .right: .bottomRightTap
        }
    }
}

extension HapticStrength {
    var title: String { rawValue.capitalized }
}

extension HUDPosition {
    var title: String { self == .centre ? "Centre" : "Above the Dock" }
}

extension GlassLook {
    var title: String {
        switch self {
        case .dock: "Dock"
        case .lens: "Lens"
        case .clear: "Clear"
        }
    }

    var explanation: String {
        switch self {
        case .dock: "Glossy and tinted, bends the edges like the Dock"
        case .lens: "Nearly invisible, with a magnifying rim"
        case .clear: "The system's clear glass: soft blur"
        }
    }
}
