import EdgewiseCore
import Observation
import SwiftUI

/// The window's three modes, in the toolbar's order.
enum WindowMode: String, CaseIterable, Identifiable, Sendable {
    case gestures, calibrate, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gestures: "Gestures"
        case .calibrate: "Calibrate"
        case .settings: "Settings"
        }
    }

    /// ⌘1, ⌘2, ⌘3.
    var key: String {
        switch self {
        case .gestures: "1"
        case .calibrate: "2"
        case .settings: "3"
        }
    }
}

/// The sections of Settings, top to bottom.
enum SettingsSection: String, CaseIterable, Identifiable, Sendable {
    case general, feedback, display, keys, edges, media, advanced, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .feedback: "Feedback"
        case .display: "Display"
        case .keys: "Keys"
        case .edges: "Edges"
        case .media: "Media"
        case .advanced: "Advanced"
        case .about: "About"
        }
    }
}

/// Where the window is: its mode, the selected zone and what the inspector shows. Shared by the toolbar, the menus
/// and every view in the window.
@MainActor @Observable final class Navigator {
    var mode: WindowMode = .gestures
    /// The zone the inspector shows; nil closes it.
    var selection: PadZone? {
        didSet { if selection != oldValue { choosing = nil } }
    }
    /// The action grid is open for this trigger.
    var choosing: Trigger?
    /// Settings scrolls to this section when it appears or when it changes.
    var settingsSection: SettingsSection?
    /// Settings being dragged on the trackpad or a size slider: drawn at once, saved when the drag ends.
    var draft: EdgewiseSettings?

    func show(_ mode: WindowMode, section: SettingsSection? = nil) {
        self.mode = mode
        if let section { settingsSection = section }
    }
}
