import AppKit
import ApplicationServices
import EdgewiseCore
import os

private let placerLog = Logger(subsystem: "com.tavsan.edgewise", category: "placement")

/// Where the window in front can go, worked out when a placement scrub begins. Rectangles are in AppKit screen
/// coordinates (origin at the bottom left of the primary display).
struct PlacementPlan: Sendable, Equatable {
    /// The slots along the strip, left to right. The slot of the layout that placed the window is `restore` while the
    /// window still sits where that put it. Always the whole strip, so the HUD can show a failure in it.
    var layouts: [PlacementHUD.Layout]
    /// Where each slot puts the window, in the order of `layouts`, on the screen that holds the window; empty when
    /// nothing can be placed.
    var targets: [CGRect]
    /// The slot the finger begins on: fill.
    var start: Int
    /// That screen's visible frame.
    var screen: CGRect?
    var appName: String?
    /// Why nothing can be placed.
    var failure: String?

    /// The strip with nothing to place, saying why.
    static func unavailable(_ failure: String, appName: String? = nil) -> PlacementPlan {
        let strip = PlacementStrip.standard
        return PlacementPlan(
            layouts: strip.map(PlacementHUD.Layout.init), targets: [], start: PlacementStrip.start(of: strip),
            screen: nil, appName: appName, failure: failure)
    }
}

extension PlacementHUD.Layout {
    init(_ layout: WindowLayout) {
        switch layout {
        case .leftHalf: self = .leftHalf
        case .fill: self = .fill
        case .rightHalf: self = .rightHalf
        case .leftThird: self = .leftThird
        case .centerThird: self = .centerThird
        case .rightThird: self = .rightThird
        case .leftTwoThirds: self = .leftTwoThirds
        case .rightTwoThirds: self = .rightTwoThirds
        case .topHalf: self = .topHalf
        case .bottomHalf: self = .bottomHalf
        case .topLeft: self = .topLeft
        case .topRight: self = .topRight
        case .bottomLeft: self = .bottomLeft
        case .bottomRight: self = .bottomRight
        case .center: self = .center
        }
    }

    init(_ slot: PlacementStrip.Slot) {
        self = slot.restores ? .restore : Self(slot.layout)
    }
}

/// The system's "Tiled windows have margins" setting (Desktop & Dock > Windows), read fresh for each placement so a
/// change applies at once. With it on, macOS's own tiling keeps `TiledWindowSpacing` points (8 when unset) from the
/// visible frame's edges and between tiles; Edgewise keeps the same gap.
struct TiledWindowMargins: Equatable {
    static let domain = "com.apple.WindowManager"
    static let enabledKey = "EnableTiledWindowMargins"
    static let spacingKey = "TiledWindowSpacing"
    static let defaultSpacing: CGFloat = 8

    /// The setting; nil when it was never set, which macOS 26 treats as off.
    var setting: Bool?
    /// `TiledWindowSpacing`, when set.
    var spacing: CGFloat?

    var enabled: Bool { setting ?? false }
    /// The gap in use, points.
    var gap: CGFloat { enabled ? max(0, spacing ?? Self.defaultSpacing) : 0 }

    static func read() -> TiledWindowMargins {
        let domain = Self.domain as CFString
        CFPreferencesAppSynchronize(domain)
        var margins = TiledWindowMargins()
        if let value = CFPreferencesCopyAppValue(enabledKey as CFString, domain) {
            margins.setting = (value as? NSNumber)?.boolValue
        }
        if let value = CFPreferencesCopyAppValue(spacingKey as CFString, domain), let number = value as? NSNumber {
            margins.spacing = CGFloat(number.doubleValue)
        }
        return margins
    }

    /// One line for `--window`.
    var summary: String {
        let setting = self.setting.map { "\(Self.enabledKey) \($0 ? 1 : 0)" } ?? "\(Self.enabledKey) not set (off)"
        let spacing = self.spacing.map { "\(Self.spacingKey) \(Int($0))" } ?? "\(Self.spacingKey) not set (8)"
        return "tiled-window margins: \(enabled ? "on" : "off") (\(setting), \(spacing)), gap \(Int(gap)) pt"
    }
}

/// Identifies a window across scrubs: by its window number when the private `_AXUIElementGetWindow` answers, else by
/// its Accessibility element (equal elements of one process are the same window).
struct WindowKey: Equatable {
    var processID: pid_t
    var number: CGWindowID?
    var element: AXUIElement

    static func == (a: WindowKey, b: WindowKey) -> Bool {
        guard a.processID == b.processID else { return false }
        if let x = a.number, let y = b.number { return x == y }
        return CFEqual(a.element, b.element)
    }
}

/// What is in front, read without touching it. `--window` prints this; a scrub acts on it.
struct WindowInspection {
    var appName: String?
    var processID: pid_t?
    var accessibilityGranted: Bool
    var role: String?
    var subrole: String?
    var windowNumber: CGWindowID?
    /// The window's frame as the Accessibility API reports it (origin top left of the primary display), and in
    /// AppKit's.
    var accessibilityFrame: CGRect?
    var appKitFrame: CGRect?
    var fullScreen = false
    var minimized = false
    var screenFrame: CGRect?
    var screenVisibleFrame: CGRect?
    var primaryFrame: CGRect?
    var margins = TiledWindowMargins()
    /// The strip for this window: every slot and where it goes.
    var strip: PlacementStrip.Plan?
    /// What Edgewise remembers of this window's last placement, if anything.
    var remembered: PlacedWindow?
    var failure: String?
    /// Kept for the commit.
    var window: AXUIElement?
    var application: AXUIElement?
    var key: WindowKey?

    var plan: PlacementPlan {
        guard let strip else { return .unavailable(failure ?? "No window to place", appName: appName) }
        return PlacementPlan(
            layouts: strip.slots.map(PlacementHUD.Layout.init),
            targets: failure == nil ? strip.slots.map(\.target) : [], start: strip.start, screen: screenVisibleFrame,
            appName: appName, failure: failure)
    }
}

/// Finds the window in front and puts it where a scrub chose, through the Accessibility API, and remembers where each
/// window it placed was before, so the same layout again puts it back.
@MainActor final class WindowPlacer {
    /// An app that does not answer must not hold the main thread for the system's default of six seconds: every
    /// Accessibility call waits at most this long, and a placement stops at the first that times out.
    private static let messagingTimeout: Float = 0.25

    private struct Pending {
        var window: AXUIElement
        var application: AXUIElement
        var key: WindowKey
        /// The window's frame when the scrub began, AppKit coordinates.
        var frame: CGRect
        /// The visible frame of its screen.
        var area: CGRect
        var slots: [PlacementStrip.Slot]
        /// What was remembered while the window still sat where Edgewise had put it.
        var kept: PlacedWindow?
        var plan: PlacementPlan
    }

    private var pending: Pending?
    private var memory = PlacementMemory<WindowKey>(capacity: 32)

    /// How many windows have a placement to undo.
    var rememberedCount: Int { memory.count }

    /// Looks at the window in front and works out the strip for it, using `memory` for the restore slot. Never moves
    /// anything.
    static func inspect(memory: PlacementMemory<WindowKey> = PlacementMemory()) -> WindowInspection {
        let granted = Permissions.isAccessibilityGranted
        var report = WindowInspection(accessibilityGranted: granted)
        let app = NSWorkspace.shared.frontmostApplication
        report.appName = app?.localizedName
        report.processID = app?.processIdentifier
        report.margins = TiledWindowMargins.read()
        let screens = NSScreen.screens
        report.primaryFrame = screens.first?.frame
        guard granted else {
            report.failure = "Needs Accessibility"
            return report
        }
        guard let app else {
            report.failure = "No window to place"
            return report
        }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, messagingTimeout)
        let front = frontWindow(of: application)
        guard let window = front.window else {
            report.failure = front.timedOut ? notResponding : "No window to place"
            return report
        }
        report.window = window
        report.application = application
        // One round trip for everything the strip needs: an app that is slow to answer is asked once, not six times.
        let names = [
            kAXRoleAttribute, kAXSubroleAttribute, kAXMinimizedAttribute, "AXFullScreen", kAXPositionAttribute,
            kAXSizeAttribute,
        ]
        let read = attributes(window, names)
        guard !read.timedOut else {
            report.failure = notResponding
            return report
        }
        report.role = read.values[0].flatMap(string)
        report.subrole = read.values[1].flatMap(string)
        report.minimized = read.values[2].flatMap(bool) == true
        report.fullScreen = read.values[3].flatMap(bool) == true
        report.windowNumber = windowNumber(of: window)
        report.key = WindowKey(processID: app.processIdentifier, number: report.windowNumber, element: window)
        guard let origin = read.values[4].flatMap(point), let size = read.values[5].flatMap(size),
            let primary = screens.first?.frame
        else {
            report.failure = "No window to place"
            return report
        }
        let axFrame = CGRect(origin: origin, size: size)
        let frame = PlacementGeometry.appKitRect(fromAccessibility: axFrame, primary: primary)
        report.accessibilityFrame = axFrame
        report.appKitFrame = frame
        let frames = screens.map(\.frame)
        if let index = PlacementGeometry.screenIndex(holding: frame, in: frames) {
            let area = screens[index].visibleFrame
            report.screenFrame = frames[index]
            report.screenVisibleFrame = area
            let remembered = report.key.flatMap { memory.recall($0) }
            report.remembered = remembered
            report.strip = PlacementStrip.plan(
                area: area, gap: report.margins.gap, window: frame, memory: remembered, screens: frames, screen: index)
        }
        report.failure = failure(of: report, window: window)
        return report
    }

    /// Why this window cannot be placed, most telling first; nil when it can.
    private static func failure(of report: WindowInspection, window: AXUIElement) -> String? {
        if report.minimized { return "Window is minimized" }
        if report.fullScreen { return "Window is full screen" }
        // Sheets, dialogs, floating panels and the desktop are not the app's own windows to arrange.
        if report.role != kAXWindowRole || report.subrole != kAXStandardWindowSubrole {
            return "Can’t place this window"
        }
        if report.strip == nil { return "No window to place" }
        if settable(window, kAXPositionAttribute) == false { return "This window can’t be moved" }
        return nil
    }

    /// Begins a placement: reads the window in front, forgets a placement that no longer holds, and keeps the window
    /// for the lift.
    func begin() -> PlacementPlan {
        let started = DispatchTime.now().uptimeNanoseconds
        let report = Self.inspect(memory: memory)
        pending = nil
        if let key = report.key, let strip = report.strip {
            if strip.forget { memory.forget(key) }
            if let window = report.window, let application = report.application, let frame = report.appKitFrame,
                let area = report.screenVisibleFrame, report.failure == nil
            {
                pending = Pending(
                    window: window, application: application, key: key, frame: frame, area: area, slots: strip.slots,
                    kept: strip.forget ? nil : report.remembered, plan: report.plan)
            }
        }
        let milliseconds = Self.milliseconds(since: started)
        let restorable = report.remembered != nil && report.strip?.forget == false
        let state = (report.failure ?? "ready") + (restorable ? ", can restore" : "")
        placerLog.info(
            "began in \(milliseconds, format: .fixed(precision: 1), privacy: .public) ms: \(state, privacy: .public)")
        return report.plan
    }

    var pendingPlan: PlacementPlan? { pending?.plan }

    /// Puts the window kept by `begin()` where slot `index` of its strip says: a layout, or back where it was before
    /// Edgewise placed it. Returns nil on success or a short reason.
    func commit(index: Int) -> String? {
        guard let held = pending else { return "No window to place" }
        pending = nil
        guard held.slots.indices.contains(index) else { return "No window to place" }
        guard Permissions.isAccessibilityGranted else { return "Needs Accessibility" }
        guard let primary = NSScreen.screens.first?.frame else { return "No window to place" }
        let slot = held.slots[index]
        let started = DispatchTime.now().uptimeNanoseconds
        // A restore goes back to the exact frame it had; a layout keeps a window the app would not resize to the
        // target inside it.
        let outcome = Self.place(
            held.window, application: held.application, at: slot.target, from: held.frame.size,
            fittingIn: slot.restores ? nil : held.area, primary: primary)
        if outcome.failure == nil {
            if slot.restores {
                memory.forget(held.key)
            } else if let record = PlacementStrip.remembering(
                slot.layout, kept: held.kept, before: held.frame, requested: slot.target,
                result: outcome.frame ?? slot.target)
            {
                memory.remember(record, for: held.key)
            } else {
                memory.forget(held.key)
            }
        }
        let milliseconds = Self.milliseconds(since: started)
        let name = slot.restores ? "restore" : slot.layout.rawValue
        let detail = outcome.detail + (outcome.failure.map { "; \($0)" } ?? "")
        let line = "\(name) in \(String(format: "%.1f", milliseconds)) ms: \(detail)"
        placerLog.info("\(line, privacy: .public)")
        return outcome.failure
    }

    // MARK: Accessibility

    private struct Outcome {
        /// The frame the window took, AppKit coordinates; nil when it could not be read back.
        var frame: CGRect?
        var failure: String?
        /// The calls and their results, for the log.
        var detail: String
    }

    /// Position, size, then position again: moving first keeps a window from being clamped to the screen it leaves,
    /// and some apps adjust the position when the size changes. Then the frame is read back: a window the app kept at
    /// another size (a minimum, size increments, a fixed size) is centred on the target and kept on screen. `previous`
    /// is its size before.
    private static func place(
        _ window: AXUIElement, application: AXUIElement, at target: CGRect, from previous: CGSize,
        fittingIn area: CGRect?, primary: CGRect
    ) -> Outcome {
        // With enhanced user interface on (assistive apps turn it on in browsers and Electron apps), an app animates
        // every frame change and drops some of them. It is off while the window moves, then back as it was.
        var value: CFTypeRef?
        let asked = AXUIElementCopyAttributeValue(application, "AXEnhancedUserInterface" as CFString, &value)
        if asked == .cannotComplete { return Outcome(failure: notResponding, detail: "enhanced interface timed out") }
        let enhanced = asked == .success && value.flatMap(bool) == true
        if enhanced { set(application, "AXEnhancedUserInterface", kCFBooleanFalse) }
        defer { if enhanced { set(application, "AXEnhancedUserInterface", kCFBooleanTrue) } }

        let rect = PlacementGeometry.accessibilityRect(fromAppKit: target, primary: primary)
        let calls: [(name: String, call: () -> AXError)] = [
            ("position", { setPosition(window, rect.origin) }),
            ("size", { setSize(window, rect.size) }),
            ("position", { setPosition(window, rect.origin) }),
        ]
        var results: [AXError] = []
        var detail: [String] = []
        for (name, call) in calls {
            let result = call()
            results.append(result)
            detail.append("\(name) \(result.rawValue)")
            // Timed out: the app is busy, and every further call would wait as long again.
            if result == .cannotComplete {
                return Outcome(failure: notResponding, detail: detail.joined(separator: ", "))
            }
        }
        if results[0] != .success && results[2] != .success {
            return Outcome(failure: "This window can’t be moved", detail: detail.joined(separator: ", "))
        }
        var frame = readFrame(window, primary: primary)
        // Kept at another size: the app refused the size, or took a size of its own. A window still at its old size
        // after an accepted change is one that resizes later; moving it now would put it off centre.
        func differs(_ a: CGSize, _ b: CGSize) -> Bool { abs(a.width - b.width) > 1 || abs(a.height - b.height) > 1 }
        if let area, let actual = frame, differs(actual.size, target.size),
            results[1] != .success || differs(actual.size, previous)
        {
            let fitted = PlacementGeometry.fitted(actual.size, to: target, in: area)
            if !PlacementGeometry.matches(fitted, actual, tolerance: 1) {
                let origin = PlacementGeometry.accessibilityRect(fromAppKit: fitted, primary: primary).origin
                let moved = setPosition(window, origin)
                detail.append("kept at \(Int(actual.width)) x \(Int(actual.height)), centred: \(moved.rawValue)")
                frame = moved == .success ? (readFrame(window, primary: primary) ?? fitted) : actual
            }
        }
        return Outcome(frame: frame, failure: nil, detail: detail.joined(separator: ", "))
    }

    private static func milliseconds(since start: UInt64) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    private static let notResponding = "App isn’t responding"

    /// The window's frame, position and size in one round trip, AppKit coordinates.
    private static func readFrame(_ window: AXUIElement, primary: CGRect) -> CGRect? {
        let read = attributes(window, [kAXPositionAttribute, kAXSizeAttribute])
        guard let origin = read.values[0].flatMap(point), let size = read.values[1].flatMap(size) else { return nil }
        return PlacementGeometry.appKitRect(fromAccessibility: CGRect(origin: origin, size: size), primary: primary)
    }

    /// The focused window, else the main window. A minimised one is returned too, so the HUD can say so. An app that
    /// does not answer in time is not asked again.
    private static func frontWindow(of application: AXUIElement) -> (window: AXUIElement?, timedOut: Bool) {
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var value: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(application, attribute as CFString, &value)
            if result == .cannotComplete { return (nil, true) }
            guard result == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { continue }
            let window = unsafeDowncast(value, to: AXUIElement.self)
            AXUIElementSetMessagingTimeout(window, messagingTimeout)
            return (window, false)
        }
        return (nil, false)
    }

    /// Several attributes in one round trip, in the order asked; one the window does not have is nil.
    private static func attributes(
        _ element: AXUIElement, _ names: [String]
    ) -> (values: [CFTypeRef?], timedOut: Bool) {
        var array: CFArray?
        let result = AXUIElementCopyMultipleAttributeValues(
            element, names as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &array)
        guard result == .success, let values = array as? [AnyObject], values.count == names.count else {
            return (Array(repeating: nil, count: names.count), result == .cannotComplete)
        }
        // A missing attribute comes back as an AXValue holding its error.
        let present = values.map { value -> CFTypeRef? in
            let isError =
                CFGetTypeID(value) == AXValueGetTypeID()
                && AXValueGetType(unsafeDowncast(value, to: AXValue.self)) == .axError
            return isError ? nil : value
        }
        return (present, false)
    }

    /// `_AXUIElementGetWindow` (private, HIServices): the window number of a window element. Looked up once; nil when
    /// this macOS does not have it, and then windows are told apart by their element.
    private typealias WindowNumberFunction = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    private static let windowNumberFunction: WindowNumberFunction? = {
        let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY)
        guard let pointer = handle.flatMap({ dlsym($0, "_AXUIElementGetWindow") }) else { return nil }
        return unsafeBitCast(pointer, to: WindowNumberFunction.self)
    }()

    static var windowNumberResolved: Bool { windowNumberFunction != nil }

    private static func windowNumber(of window: AXUIElement) -> CGWindowID? {
        guard let function = windowNumberFunction else { return nil }
        var number: CGWindowID = 0
        guard function(window, &number) == .success, number != 0 else { return nil }
        return number
    }

    private static func settable(_ element: AXUIElement, _ name: String) -> Bool? {
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success else { return nil }
        return settable.boolValue
    }

    @discardableResult
    private static func set(_ element: AXUIElement, _ name: String, _ value: CFTypeRef) -> AXError {
        AXUIElementSetAttributeValue(element, name as CFString, value)
    }

    private static func setPosition(_ window: AXUIElement, _ origin: CGPoint) -> AXError {
        var origin = origin
        guard let value = AXValueCreate(.cgPoint, &origin) else { return .failure }
        return set(window, kAXPositionAttribute, value)
    }

    private static func setSize(_ window: AXUIElement, _ size: CGSize) -> AXError {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return .failure }
        return set(window, kAXSizeAttribute, value)
    }

    private static func string(_ value: CFTypeRef) -> String? {
        guard CFGetTypeID(value) == CFStringGetTypeID() else { return nil }
        return unsafeDowncast(value, to: CFString.self) as String
    }

    private static func bool(_ value: CFTypeRef) -> Bool? {
        guard CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return CFBooleanGetValue(unsafeDowncast(value, to: CFBoolean.self))
    }

    private static func point(_ value: CFTypeRef) -> CGPoint? {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgPoint, &point) ? point : nil
    }

    private static func size(_ value: CFTypeRef) -> CGSize? {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgSize, &size) ? size : nil
    }
}
