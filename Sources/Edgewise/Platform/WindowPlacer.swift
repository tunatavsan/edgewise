import AppKit
import ApplicationServices
import EdgewiseCore
import os

private let placerLog = Logger(subsystem: "com.tavsan.edgewise", category: "placement")

/// Where the window in front can go, worked out when a placement scrub begins. Rectangles are in AppKit screen
/// coordinates (origin at the bottom left of the primary display).
struct PlacementPlan: Sendable, Equatable {
    /// Left half, fill, right half, on the screen that holds the window; empty when nothing can be placed.
    var targets: [CGRect]
    /// That screen's visible frame.
    var screen: CGRect?
    var appName: String?
    /// Why nothing can be placed.
    var failure: String?
}

/// What is in front, read without touching it. `--window` prints this; a scrub acts on it.
struct WindowInspection {
    var appName: String?
    var processID: pid_t?
    var accessibilityGranted: Bool
    /// The window's frame as the Accessibility API reports it (origin top left of the primary display), and in AppKit's.
    var accessibilityFrame: CGRect?
    var appKitFrame: CGRect?
    var fullScreen = false
    var screenFrame: CGRect?
    var screenVisibleFrame: CGRect?
    var primaryFrame: CGRect?
    var targets: [CGRect] = []
    var failure: String?
    /// Kept for the commit; the Accessibility element of the window.
    var window: AXUIElement?

    var plan: PlacementPlan {
        PlacementPlan(targets: failure == nil ? targets : [], screen: screenVisibleFrame, appName: appName, failure: failure)
    }
}

/// Finds the window in front and puts it where a scrub chose, through the Accessibility API.
@MainActor final class WindowPlacer {
    /// An app that does not answer must not hold the main thread for the system's default of six seconds.
    private static let messagingTimeout: Float = 0.25

    private var pending: (window: AXUIElement, plan: PlacementPlan)?

    /// Looks at the window in front. Never moves anything.
    static func inspect() -> WindowInspection {
        let granted = Permissions.isAccessibilityGranted
        var report = WindowInspection(accessibilityGranted: granted)
        let app = NSWorkspace.shared.frontmostApplication
        report.appName = app?.localizedName
        report.processID = app?.processIdentifier
        let screens = NSScreen.screens
        report.primaryFrame = screens.first?.frame
        guard granted else {
            report.failure = "Needs Accessibility"
            return report
        }
        guard let app, let window = focusedWindow(of: app.processIdentifier) else {
            report.failure = "No window to place"
            return report
        }
        report.window = window
        if bool(window, "AXFullScreen") == true {
            report.fullScreen = true
            report.failure = "Window is full screen"
        }
        guard let origin = point(window, kAXPositionAttribute), let size = size(window, kAXSizeAttribute),
            let primary = screens.first?.frame
        else {
            report.failure = report.failure ?? "No window to place"
            return report
        }
        let axFrame = CGRect(origin: origin, size: size)
        let frame = PlacementGeometry.appKitRect(fromAccessibility: axFrame, primary: primary)
        report.accessibilityFrame = axFrame
        report.appKitFrame = frame
        if let index = PlacementGeometry.screenIndex(holding: frame, in: screens.map(\.frame)) {
            report.screenFrame = screens[index].frame
            report.screenVisibleFrame = screens[index].visibleFrame
            report.targets = PlacementGeometry.targets(in: screens[index].visibleFrame)
        }
        return report
    }

    /// Begins a placement: reads the window in front and keeps it for the lift.
    func begin() -> PlacementPlan {
        let report = Self.inspect()
        if let window = report.window, report.failure == nil {
            pending = (window, report.plan)
        } else {
            pending = nil
        }
        return report.plan
    }

    var pendingPlan: PlacementPlan? { pending?.plan }

    /// Moves and resizes the window kept by `begin()` to its layout `index` (0 left half, 1 fill, 2 right half). Returns
    /// nil on success or a short reason.
    func commit(index: Int) -> String? {
        guard let held = pending else { return "No window to place" }
        pending = nil
        guard held.plan.targets.indices.contains(index) else { return "No window to place" }
        guard Permissions.isAccessibilityGranted else { return "Needs Accessibility" }
        guard let primary = NSScreen.screens.first?.frame else { return "No window to place" }
        let target = PlacementGeometry.accessibilityRect(fromAppKit: held.plan.targets[index], primary: primary)
        return Self.place(held.window, at: target)
    }

    // MARK: Accessibility

    /// Position, size, then position again: moving first keeps a window from being clamped to the screen it leaves, and
    /// some apps adjust the position when the size changes.
    private static func place(_ window: AXUIElement, at rect: CGRect) -> String? {
        var origin = rect.origin
        var size = rect.size
        guard let originValue = AXValueCreate(.cgPoint, &origin), let sizeValue = AXValueCreate(.cgSize, &size) else {
            return "Could not place the window"
        }
        let first = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, originValue)
        let resized = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        let second = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, originValue)
        placerLog.info("placed: position \(first.rawValue), size \(resized.rawValue), position \(second.rawValue)")
        if first != .success && second != .success { return "This window can’t be moved" }
        if resized != .success { return "This window can’t be resized" }
        return nil
    }

    private static func focusedWindow(of processID: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, attribute as CFString, &value) == .success, let value,
                CFGetTypeID(value) == AXUIElementGetTypeID()
            else { continue }
            let window = unsafeDowncast(value, to: AXUIElement.self)
            AXUIElementSetMessagingTimeout(window, messagingTimeout)
            if bool(window, kAXMinimizedAttribute) == true { continue }
            return window
        }
        return nil
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func bool(_ element: AXUIElement, _ name: String) -> Bool? {
        guard let value = attribute(element, name), CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return CFBooleanGetValue(unsafeDowncast(value, to: CFBoolean.self))
    }

    private static func point(_ element: AXUIElement, _ name: String) -> CGPoint? {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgPoint, &point) ? point : nil
    }

    private static func size(_ element: AXUIElement, _ name: String) -> CGSize? {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgSize, &size) ? size : nil
    }
}
