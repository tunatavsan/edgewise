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
    // The window in front: the top edge's middle (fill, or back, or centred), the yellow button's minimize, the green
    // button's full screen, Hide, the red button's close, and the same place on the next display.
    case fillOrCenterWindow, minimizeWindow, toggleFullScreen, hideApp, closeWindow, moveToNextDisplay
    // Spaces, by the system's own shortcuts (Control-Left and Control-Right unless changed).
    case previousSpace, nextSpace
    // System.
    case spotlight, notificationCenter, emojiAndSymbols, sleepDisplay
    /// The system's own shortcuts for a screenshot of an area: Command-Shift-4 saves a file, Control-Command-Shift-4
    /// copies it. No screen recording permission: the system takes the picture.
    case screenshotArea, screenshotAreaToClipboard

    /// The actions offered in a picker, without the ones that need a value.
    public static let library: [Action] = [
        .none, .playPause, .nextTrack, .previousTrack, .skipForward, .skipBackward, .muteToggle,
        .fillOrCenterWindow, .minimizeWindow, .toggleFullScreen, .closeWindow, .hideApp, .moveToNextDisplay,
        .missionControl, .appExpose, .showDesktop, .launchpad, .previousSpace, .nextSpace,
        .spotlight, .notificationCenter, .emojiAndSymbols, .lockScreen, .sleepDisplay,
        .screenshotArea, .screenshotAreaToClipboard, .screenshot,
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
        case .fillOrCenterWindow: "Fill or center window"
        case .minimizeWindow: "Minimize window"
        case .toggleFullScreen: "Full screen on or off"
        case .hideApp: "Hide app"
        case .closeWindow: "Close window"
        case .moveToNextDisplay: "Move window to next display"
        case .previousSpace: "Previous Space"
        case .nextSpace: "Next Space"
        case .spotlight: "Spotlight"
        case .notificationCenter: "Notification Center"
        case .emojiAndSymbols: "Emoji & Symbols"
        case .sleepDisplay: "Sleep display"
        case .screenshotArea: "Screenshot of an area"
        case .screenshotAreaToClipboard: "Screenshot of an area to the clipboard"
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
        case .fillOrCenterWindow: "rectangle.inset.filled"
        case .minimizeWindow: "dock.arrow.down.rectangle"
        case .toggleFullScreen: "arrow.up.left.and.arrow.down.right"
        case .hideApp: "eye.slash"
        case .closeWindow: "xmark.rectangle"
        case .moveToNextDisplay: "display.2"
        case .previousSpace: "rectangle.lefthalf.inset.filled.arrow.left"
        case .nextSpace: "rectangle.righthalf.inset.filled.arrow.right"
        case .spotlight: "magnifyingglass"
        case .notificationCenter: "bell.badge"
        case .emojiAndSymbols: "face.smiling"
        case .sleepDisplay: "moon.zzz"
        case .screenshotArea: "rectangle.dashed"
        case .screenshotAreaToClipboard: "rectangle.dashed.and.paperclip"
        }
    }

    /// The action posts keyboard events or works another app's window or menu bar through the Accessibility API, which
    /// macOS allows only with the Accessibility permission.
    public var needsAccessibility: Bool {
        switch self {
        case .keyboardShortcut, .fillOrCenterWindow, .minimizeWindow, .toggleFullScreen, .closeWindow,
            .moveToNextDisplay, .previousSpace, .nextSpace, .spotlight, .notificationCenter, .emojiAndSymbols,
            .screenshotArea, .screenshotAreaToClipboard:
            true
        default: false
        }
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
