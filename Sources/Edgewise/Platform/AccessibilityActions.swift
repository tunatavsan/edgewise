import AppKit
import ApplicationServices
import EdgewiseCore
import os

private let accessibilityLog = Logger(subsystem: "com.tavsan.edgewise", category: "actions")

/// What a window action does to the window in front.
enum WindowCommand: String, Sendable, Equatable {
    case fillOrCenter, minimize, fullScreen, close, nextDisplay

    init?(_ action: Action) {
        switch action {
        case .fillOrCenterWindow: self = .fillOrCenter
        case .minimizeWindow: self = .minimize
        case .toggleFullScreen: self = .fullScreen
        case .closeWindow: self = .close
        case .moveToNextDisplay: self = .nextDisplay
        default: return nil
        }
    }

    var summary: String {
        switch self {
        case .fillOrCenter:
            "the top edge's middle (fill, put back or centre) through window placement (needs Accessibility; granted)"
        case .minimize: "AXMinimized on the window in front (needs Accessibility; granted)"
        case .fullScreen: "AXFullScreen on the window in front, turned over (needs Accessibility; granted)"
        case .close: "press the close button of the window in front (needs Accessibility; granted)"
        case .nextDisplay: "same place and size on the next display (needs Accessibility; granted)"
        }
    }
}

extension WindowPlacer {
    /// Carries out a window action on the window in front. Returns nil when it was done or started, otherwise a short
    /// reason. Fill or center is exactly the top edge's middle: the same plan, the same memory of where the window was,
    /// the same move off the main thread, gliding when `glide`. The rest act on the window at once.
    func perform(_ command: WindowCommand, glide: Bool) -> String? {
        switch command {
        case .fillOrCenter:
            let plan = begin()
            if let failure = plan.failure { return failure }
            return commit(index: PlacementPad.Choice.middle.rawValue, animate: glide) { failure in
                if let failure {
                    accessibilityLog.info("fill or center failed under way: \(failure, privacy: .public)")
                }
            }
        case .nextDisplay:
            return moveToNextDisplay()
        case .minimize, .fullScreen, .close:
            return Self.act(command)
        }
    }

    /// Minimise, full screen and close: one attribute or one button of the focused window, the way the window's own
    /// buttons do it, so the app animates it as usual.
    private static func act(_ command: WindowCommand) -> String? {
        guard Permissions.isAccessibilityGranted else { return "Needs Accessibility" }
        guard let app = NSWorkspace.shared.frontmostApplication else { return "No window" }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, messagingTimeout)
        let front = frontWindow(of: application)
        guard let window = front.window else { return front.timedOut ? notResponding : "No window" }
        switch command {
        case .minimize:
            let result = set(window, kAXMinimizedAttribute, kCFBooleanTrue)
            if result == .success { return nil }
            if result == .cannotComplete { return notResponding }
            // An app that will not take the attribute may still have the yellow button.
            return press(window, button: kAXMinimizeButtonAttribute) ? nil : "This window can’t be minimized"
        case .fullScreen:
            let read = attributes(window, ["AXFullScreen"])
            if read.timedOut { return notResponding }
            // A window without the attribute cannot go full screen (panels, fixed-size windows).
            guard let value = read.values[0], let on = bool(value) else { return "This window can’t go full screen" }
            let result = set(window, "AXFullScreen", on ? kCFBooleanFalse : kCFBooleanTrue)
            if result == .success { return nil }
            return result == .cannotComplete ? notResponding : "This window can’t go full screen"
        case .close:
            return press(window, button: kAXCloseButtonAttribute) ? nil : "This window can’t be closed"
        case .fillOrCenter, .nextDisplay:
            return nil
        }
    }

    /// Presses one of the window's title bar buttons.
    private static func press(_ window: AXUIElement, button name: String) -> Bool {
        let read = attributes(window, [name])
        guard let value = read.values[0], CFGetTypeID(value) == AXUIElementGetTypeID() else { return false }
        let button = unsafeDowncast(value, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(button, messagingTimeout)
        return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
    }
}

/// Notification Center has no public way in: it opens from the clock at the end of the menu bar. The clock is a menu
/// extra with the Accessibility identifier `com.apple.menuextra.clock`, held by the menu bar agent on macOS 27 (one
/// hosting group under its extras bar) and by Control Center on earlier systems. It is found by that identifier, never
/// by position or title, and pressed the way a click would.
enum MenuBarClock {
    static let identifier = "com.apple.menuextra.clock"
    /// The apps that have held the system's menu extras, newest first.
    static let owners = ["com.apple.MenuBarAgent", "com.apple.controlcenter", "com.apple.systemuiserver"]

    /// The clock and the app that holds it, found without pressing anything; nil when it is not in the menu bar or
    /// Accessibility is not granted.
    static func find() -> (element: AXUIElement, owner: String)? {
        guard AXIsProcessTrusted() else { return nil }
        for owner in owners {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: owner).first else {
                continue
            }
            let application = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(application, WindowPlacer.messagingTimeout)
            let read = WindowPlacer.attributes(application, ["AXExtrasMenuBar"])
            guard let value = read.values[0], CFGetTypeID(value) == AXUIElementGetTypeID() else { continue }
            // Control Center's extras sit right under its bar; the menu bar agent's one hosting group further down.
            if let clock = search(unsafeDowncast(value, to: AXUIElement.self), depth: 2) { return (clock, owner) }
        }
        return nil
    }

    private static func search(_ element: AXUIElement, depth: Int) -> AXUIElement? {
        let read = WindowPlacer.attributes(element, [kAXChildrenAttribute])
        guard let children = read.values[0] as? [AXUIElement] else { return nil }
        for child in children {
            let found = WindowPlacer.attributes(child, ["AXIdentifier"]).values[0].flatMap(WindowPlacer.string)
            if found == identifier { return child }
        }
        guard depth > 1 else { return nil }
        for child in children {
            if let clock = search(child, depth: depth - 1) { return clock }
        }
        return nil
    }

    /// Opens Notification Center (or closes it, as a second click on the clock does).
    @MainActor static func press() -> String? {
        guard AXIsProcessTrusted() else { return "Needs Accessibility" }
        guard let clock = find() else { return "No clock in the menu bar" }
        let result = AXUIElementPerformAction(clock.element, kAXPressAction as CFString)
        if result == .success { return nil }
        return result == .cannotComplete ? WindowPlacer.notResponding : "Couldn’t open Notification Center"
    }
}

/// The system shortcuts as set in Keyboard Shortcuts, read fresh for each action so a change applies at once. Never
/// written.
enum SymbolicHotKeys {
    static let domain = "com.apple.symbolichotkeys"
    static let key = "AppleSymbolicHotKeys"

    static func read() -> [String: Any]? {
        let domain = Self.domain as CFString
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesCopyAppValue(key as CFString, domain) as? [String: Any]
    }
}
