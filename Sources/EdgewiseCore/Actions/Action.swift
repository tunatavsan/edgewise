import Foundation

/// A discrete gesture the user can bind to an action. Edge slides (volume, brightness) and the top-edge slide are
/// continuous and set elsewhere (`EdgeSettings`, `TopSettings`).
public enum Trigger: String, Codable, Sendable, CaseIterable, Identifiable {
    case bottomLeftTap, bottomMiddleTap, bottomRightTap
    case bottomFlickLeft, bottomFlickRight
    case topLeftDoubleTap, topRightDoubleTap

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .bottomLeftTap: "Tap bottom left"
        case .bottomMiddleTap: "Tap bottom middle"
        case .bottomRightTap: "Tap bottom right"
        case .bottomFlickLeft: "Flick left along the bottom"
        case .bottomFlickRight: "Flick right along the bottom"
        case .topLeftDoubleTap: "Double-tap top-left corner"
        case .topRightDoubleTap: "Double-tap top-right corner"
        }
    }
}

/// A key and its modifiers, for an action that presses a keyboard shortcut.
public struct KeyCombo: Codable, Sendable, Hashable {
    /// A virtual key code (`kVK_…`).
    public var keyCode: UInt16
    /// `CGEventFlags` raw value of the modifiers (command, option, control, shift).
    public var modifiers: UInt64
    /// How the shortcut is written, for example "⌃⇥".
    public var display: String

    public init(keyCode: UInt16, modifiers: UInt64, display: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.display = display
    }
}

/// Something a trigger does.
public enum Action: Codable, Sendable, Hashable {
    case none
    // Media, for whatever app is playing.
    case playPause, nextTrack, previousTrack
    /// Forward or back by `MediaSettings.skipSeconds`.
    case skipForward, skipBackward
    // System.
    case muteToggle
    case missionControl, appExpose, showDesktop, launchpad
    case lockScreen, screenshot
    case openApp(bundleID: String)
    case runShortcut(name: String)
    case keyboardShortcut(KeyCombo)

    /// The actions offered in a picker, without the ones that need a value.
    public static let library: [Action] = [
        .none, .playPause, .nextTrack, .previousTrack, .skipForward, .skipBackward, .muteToggle, .missionControl,
        .appExpose, .showDesktop, .launchpad, .lockScreen, .screenshot,
    ]

    public var title: String {
        switch self {
        case .none: "Nothing"
        case .playPause: "Play or pause"
        case .nextTrack: "Next track"
        case .previousTrack: "Previous track"
        case .skipForward: "Skip forward"
        case .skipBackward: "Skip back"
        case .muteToggle: "Mute or unmute"
        case .missionControl: "Mission Control"
        case .appExpose: "App windows"
        case .showDesktop: "Show desktop"
        case .launchpad: "Apps"
        case .lockScreen: "Lock screen"
        case .screenshot: "Screenshot"
        case .openApp: "Open app"
        case .runShortcut(let name): "Run “\(name)”"
        case .keyboardShortcut(let combo): "Press \(combo.display)"
        }
    }

    /// An SF Symbol for the action.
    public var symbol: String {
        switch self {
        case .none: "circle.slash"
        case .playPause: "playpause.fill"
        case .nextTrack: "forward.end.fill"
        case .previousTrack: "backward.end.fill"
        case .skipForward: "goforward"
        case .skipBackward: "gobackward"
        case .muteToggle: "speaker.slash.fill"
        case .missionControl: "rectangle.3.group"
        case .appExpose: "rectangle.on.rectangle"
        case .showDesktop: "menubar.dock.rectangle"
        case .launchpad: "square.grid.3x3"
        case .lockScreen: "lock.fill"
        case .screenshot: "camera.viewfinder"
        case .openApp: "app"
        case .runShortcut: "square.2.layers.3d"
        case .keyboardShortcut: "command"
        }
    }

    /// The action posts keyboard events, which macOS allows only with the Accessibility permission.
    public var needsAccessibility: Bool {
        if case .keyboardShortcut = self { return true }
        return false
    }

    /// The action controls media playback.
    public var isMedia: Bool {
        switch self {
        case .playPause, .nextTrack, .previousTrack, .skipForward, .skipBackward: true
        default: false
        }
    }
}

/// What each trigger does. Stored by trigger name, so the JSON reads plainly and an unknown name is ignored.
public struct Bindings: Codable, Sendable, Equatable {
    private var actions: [String: Action]

    public static let defaults: [Trigger: Action] = [
        .bottomLeftTap: .skipBackward,
        .bottomMiddleTap: .playPause,
        .bottomRightTap: .skipForward,
        .bottomFlickLeft: .previousTrack,
        .bottomFlickRight: .nextTrack,
        .topLeftDoubleTap: .missionControl,
        .topRightDoubleTap: .muteToggle,
    ]

    public init() {
        actions = Dictionary(uniqueKeysWithValues: Self.defaults.map { ($0.key.rawValue, $0.value) })
    }

    public subscript(trigger: Trigger) -> Action {
        get { actions[trigger.rawValue] ?? Self.defaults[trigger] ?? .none }
        set { actions[trigger.rawValue] = newValue }
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let container = try decoder.singleValueContainer()
        // Each entry on its own: one action that no longer decodes keeps that trigger's default, not all of them.
        guard let raw = try? container.decode([String: AnyAction].self) else { return }
        for (name, entry) in raw {
            guard let trigger = Trigger(rawValue: name), let action = entry.action else { continue }
            self[trigger] = action
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(actions)
    }

    private struct AnyAction: Decodable {
        let action: Action?
        init(from decoder: Decoder) throws { action = try? Action(from: decoder) }
    }
}
