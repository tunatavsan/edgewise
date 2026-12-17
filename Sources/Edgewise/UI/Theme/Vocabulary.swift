import AppKit
import EdgewiseCore
import SwiftUI

/// How the interface names, draws and sorts actions. `Action.title` and `Action.symbol` are the contract's words;
/// these add the skip length and the chosen app so a tile can say "Back 10 s" or "Open Notes".
@MainActor enum ActionStyle {
    static func category(_ action: Action) -> ActionCategory {
        switch action {
        case .none: .none
        case .muteToggle: .sound
        case .playPause, .nextTrack, .previousTrack, .skipForward, .skipBackward: .media
        case .missionControl, .appExpose, .showDesktop, .launchpad, .previousSpace, .nextSpace, .fillOrCenterWindow,
            .minimizeWindow, .toggleFullScreen, .hideApp, .closeWindow, .moveToNextDisplay:
            .switching
        default: .system
        }
    }

    static func symbol(_ action: Action, skipSeconds: Double) -> String {
        let seconds = Int(skipSeconds.rounded())
        let drawn = MediaSettings.skipChoices.contains(Double(seconds))
        switch action {
        case .skipBackward: return drawn ? "gobackward.\(seconds)" : "gobackward"
        case .skipForward: return drawn ? "goforward.\(seconds)" : "goforward"
        default: return action.symbol
        }
    }

    /// A few words for a tile or a zone.
    static func shortTitle(_ action: Action, skipSeconds: Double) -> String {
        let seconds = Int(skipSeconds.rounded())
        switch action {
        case .none: return "Nothing"
        case .playPause: return "Play/Pause"
        case .nextTrack: return "Next"
        case .previousTrack: return "Previous"
        case .skipForward: return "Forward \(seconds) s"
        case .skipBackward: return "Back \(seconds) s"
        case .muteToggle: return "Mute"
        case .appExpose: return "App windows"
        case .launchpad: return "Apps"
        case .fillOrCenterWindow: return "Fill or center"
        case .minimizeWindow: return "Minimize"
        case .toggleFullScreen: return "Full screen"
        case .moveToNextDisplay: return "Next display"
        case .notificationCenter: return "Notifications"
        case .screenshot: return "Screenshot tools"
        case .screenshotArea: return "Area to file"
        case .screenshotAreaToClipboard: return "Area to clipboard"
        case .openApp(let bundleID): return AppLookup.name(for: bundleID) ?? "Open app"
        case .runShortcut(let name): return name
        case .keyboardShortcut(let combo): return combo.display
        default: return action.title
        }
    }

    /// The full name, for the inspector.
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

/// The action grid's groups, in order. Actions that need a value (an app, a shortcut, keys) are chosen with a
/// sheet of their own and stand for their whole kind in the grid; they make up Custom.
enum ActionGroup: CaseIterable, Identifiable {
    case media, windows, system, screenshots, custom

    var id: Self { self }

    var title: String {
        switch self {
        case .media: "Media"
        case .windows: "Windows"
        case .system: "System"
        case .screenshots: "Screenshots"
        case .custom: "Custom"
        }
    }

    /// What a tile in the group stands for.
    enum Entry: Hashable {
        case action(Action)
        case chooseApp, chooseShortcut, recordKeys
    }

    var entries: [Entry] {
        switch self {
        case .media:
            [.playPause, .previousTrack, .nextTrack, .skipBackward, .skipForward, .muteToggle].map(Entry.action)
        case .windows:
            // The window in front, then the Dock's overviews, then the Spaces: four rows of three in the grid.
            [
                .fillOrCenterWindow, .minimizeWindow, .toggleFullScreen, .closeWindow, .hideApp, .moveToNextDisplay,
                .missionControl, .appExpose, .showDesktop, .launchpad, .previousSpace, .nextSpace,
            ].map(Entry.action)
        case .system:
            [.spotlight, .notificationCenter, .emojiAndSymbols, .lockScreen, .sleepDisplay].map(Entry.action)
        case .screenshots: [.screenshotArea, .screenshotAreaToClipboard, .screenshot].map(Entry.action)
        case .custom: [.chooseApp, .chooseShortcut, .recordKeys]
        }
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
        case .volume: .sound
        case .brightness: .light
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
        case .windowPlacement: "Window placement"
        case .outputDevice: "Sound output"
        case .appSwitcher: "App switcher"
        case .tabs: "Tabs"
        case .off: "Off"
        }
    }

    var symbol: String {
        switch self {
        case .windowPlacement: "rectangle.split.2x1"
        case .outputDevice: "airpodspro"
        case .appSwitcher: "square.stack.3d.forward.dottedline.fill"
        case .tabs: "rectangle.topthird.inset.filled"
        case .off: "minus"
        }
    }

    var explanation: String {
        switch self {
        case .windowPlacement:
            "Rest, then move like a joystick: left, right, up or down for that half, a diagonal for a quarter. Lift "
                + "without moving to fill the window, or to shrink a filled one to the middle. Needs Accessibility."
        case .outputDevice: "Rest, then slide to choose where the sound goes. Lift to switch."
        case .appSwitcher: "Steps through your open apps, most recent first. Lift to switch."
        case .tabs: "Steps through the tabs of the app in front. Needs Accessibility."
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

    var title: String {
        switch self {
        case .left: "Bottom left"
        case .middle: "Bottom middle"
        case .right: "Bottom right"
        }
    }
}

extension HapticStrength {
    var title: String { rawValue.capitalized }
}

extension GlassLook {
    var title: String {
        switch self {
        case .dock: "Frosted"
        case .lens: "Smoke"
        case .clear: "Light"
        }
    }

}
