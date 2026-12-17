import AppKit
import ApplicationServices
import EdgewiseCore
import os
import Synchronization

private let placerLog = Logger(subsystem: "com.tavsan.edgewise", category: "placement")

/// Where the window in front can go, worked out when a placement begins. Rectangles are in AppKit screen coordinates
/// (origin at the bottom left of the primary display).
struct PlacementPlan: Sendable, Equatable {
    /// The nine choices in `PlacementPad.Choice` order: the middle (fill or center, whichever the middle does
    /// for this window), then left, right, top and bottom halves, then top left, top right, bottom left and bottom
    /// right quarters. Always all nine, so the HUD can show a failure in it.
    var layouts: [PlacementHUD.Layout]
    /// Where each choice puts the window, in the order of `layouts`, on the screen that holds the window; empty when
    /// nothing can be placed.
    var targets: [CGRect]
    /// The choice the finger begins on: the middle (0).
    var start: Int
    /// That screen's visible frame.
    var screen: CGRect?
    var appName: String?
    /// Why nothing can be placed.
    var failure: String?

    /// The nine choices with the middle as fill: what a window that does not fill its screen is offered.
    static let choices: [PlacementHUD.Layout] = PlacementPad.Choice.allCases.map { .init($0.layout ?? .fill) }

    /// The choices with nothing to place, saying why.
    static func unavailable(_ failure: String, appName: String? = nil) -> PlacementPlan {
        PlacementPlan(layouts: choices, targets: [], start: 0, screen: nil, appName: appName, failure: failure)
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
    /// The choices for this window: every one and where it goes, and what the middle does.
    var pad: PlacementPad.Plan?
    /// What Edgewise remembers of this window's last placement, if anything.
    var remembered: PlacedWindow?
    var failure: String?
    /// Kept for the commit.
    var window: AXUIElement?
    var application: AXUIElement?
    var key: WindowKey?

    var plan: PlacementPlan {
        guard let pad else { return .unavailable(failure ?? "No window to place", appName: appName) }
        return PlacementPlan(
            layouts: pad.slots.map(PlacementHUD.Layout.init),
            targets: failure == nil ? pad.slots.map(\.target) : [], start: 0, screen: screenVisibleFrame,
            appName: appName, failure: failure)
    }
}

/// Finds the window in front and puts it where the finger chose, through the Accessibility API, and remembers where
/// each window it placed was before, so the middle can put a filled window back.
///
/// The window glides to its target on `WindowMover`'s own queue, never on the main thread, so the HUD's display link
/// keeps its frames. Memory is kept here, on the main actor: it is written when the move starts (with the target, so a
/// second placement during the glide sees where the window is going) and corrected when the move has finished.
@MainActor final class WindowPlacer {
    /// An app that does not answer must not hold the main thread for the system's default of six seconds: every
    /// Accessibility call waits at most this long, and a placement stops at the first that times out.
    nonisolated static let messagingTimeout: Float = 0.25

    private struct Pending {
        var window: AXUIElement
        var application: AXUIElement
        var key: WindowKey
        /// The window's frame when the placement began, AppKit coordinates (the target of a glide still running).
        var frame: CGRect
        /// The visible frame of its screen.
        var area: CGRect
        var slots: [PlacementStrip.Slot]
        /// What was remembered while the window still sat where Edgewise had put it.
        var kept: PlacedWindow?
        var plan: PlacementPlan
    }

    /// A move under way: which window, where it goes, and the move's number (a newer one supersedes it).
    private struct InFlight {
        var key: WindowKey
        var target: CGRect
        var generation: Int
    }

    private var pending: Pending?
    private var inFlight: InFlight?
    private var memory = PlacementMemory<WindowKey>(capacity: 32)
    private let mover = WindowMover()

    /// How many windows have a placement to undo.
    var rememberedCount: Int { memory.count }

    /// Looks at the window in front and works out the choices for it, using `memory` for the middle's centred size.
    /// `heading` is a window still gliding and where it goes: that window is planned from its target. Never moves
    /// anything.
    static func inspect(
        memory: PlacementMemory<WindowKey> = PlacementMemory(), heading: (key: WindowKey, frame: CGRect)? = nil
    ) -> WindowInspection {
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
        // One round trip for everything the plan needs: an app that is slow to answer is asked once, not six times.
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
        var frame = PlacementGeometry.appKitRect(fromAccessibility: axFrame, primary: primary)
        report.accessibilityFrame = axFrame
        report.appKitFrame = frame
        if let heading, heading.key == report.key {
            frame = heading.frame
            report.appKitFrame = frame
        }
        let frames = screens.map(\.frame)
        if let index = PlacementGeometry.screenIndex(holding: frame, in: frames) {
            let area = screens[index].visibleFrame
            report.screenFrame = frames[index]
            report.screenVisibleFrame = area
            let remembered = report.key.flatMap { memory.recall($0) }
            report.remembered = remembered
            report.pad = PlacementPad.plan(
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
        if report.pad == nil { return "No window to place" }
        if settable(window, kAXPositionAttribute) == false { return "This window can’t be moved" }
        return nil
    }

    /// Begins a placement: reads the window in front, forgets a placement that no longer holds, and keeps the window
    /// for the lift.
    func begin() -> PlacementPlan {
        let started = DispatchTime.now().uptimeNanoseconds
        let report = Self.inspect(memory: memory, heading: inFlight.map { ($0.key, $0.target) })
        pending = nil
        if let key = report.key, let pad = report.pad {
            if pad.forget { memory.forget(key) }
            if let window = report.window, let application = report.application, let frame = report.appKitFrame,
                let area = report.screenVisibleFrame, report.failure == nil
            {
                pending = Pending(
                    window: window, application: application, key: key, frame: frame, area: area, slots: pad.slots,
                    kept: pad.forget ? nil : report.remembered, plan: report.plan)
            }
        }
        let milliseconds = Self.milliseconds(since: started)
        let middle = report.pad.map { ", middle \($0.middle.rawValue)" } ?? ""
        let state = (report.failure ?? "ready") + middle
        placerLog.info(
            "began in \(milliseconds, format: .fixed(precision: 1), privacy: .public) ms: \(state, privacy: .public)")
        return report.plan
    }

    var pendingPlan: PlacementPlan? { pending?.plan }

    /// Puts the window kept by `begin()` where choice `index` says (`PlacementPad.Choice` order): a layout, or back
    /// where it was before Edgewise placed it. `animate`: glide there (never under Reduce Motion). Returns a short
    /// reason when nothing was started; otherwise nil, and `finished` runs on the main actor once the window is
    /// there, with nil or a reason. A move superseded by a newer one does not report.
    func commit(
        index: Int, animate: Bool, finished: @escaping @MainActor @Sendable (String?) -> Void = { _ in }
    ) -> String? {
        guard let held = pending else { return "No window to place" }
        pending = nil
        guard held.slots.indices.contains(index) else { return "No window to place" }
        guard Permissions.isAccessibilityGranted else { return "Needs Accessibility" }
        guard let primary = NSScreen.screens.first?.frame else { return "No window to place" }
        let slot = held.slots[index]
        let name = slot.restores ? "restore" : slot.layout.rawValue
        // Written now, with the target as the result, so a placement begun during the glide sees where the window is
        // going; corrected with the frame the window took once it is there.
        let before = memory.recall(held.key)
        func record(result: CGRect) {
            if slot.restores {
                memory.forget(held.key)
            } else if let record = PlacementStrip.remembering(
                slot.layout, kept: held.kept, before: held.frame, requested: slot.target, result: result)
            {
                memory.remember(record, for: held.key)
            } else {
                memory.forget(held.key)
            }
        }
        record(result: slot.target)
        let glides = animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let generation = mover.nextGeneration()
        inFlight = InFlight(key: held.key, target: slot.target, generation: generation)
        let job = WindowMover.Job(
            window: held.window, application: held.application, target: slot.target, previous: held.frame.size,
            area: slot.restores ? nil : held.area, bounds: held.area, primary: primary, glides: glides,
            generation: generation, name: name)
        let key = held.key
        mover.run(job) { [weak self] outcome in
            guard let self else { return }
            if self.inFlight?.generation == generation { self.inFlight = nil }
            guard !outcome.superseded else { return }
            if outcome.failure != nil {
                // Nothing moved as planned: what was remembered before stands.
                if let before { self.memory.remember(before, for: key) } else { self.memory.forget(key) }
            } else {
                record(result: outcome.frame ?? slot.target)
            }
            finished(outcome.failure)
        }
        return nil
    }

    /// Moves the window in front to the next display (`PlacementGeometry.nextScreenIndex`) with its place and size kept
    /// in proportion to the visible frame, through the same mover as a placement. It jumps rather than glides: a
    /// window cannot be shown across two displays that have their own Spaces, so the frames in between would not be
    /// seen. Whatever the middle remembered for the window belongs to the screen it left and is forgotten.
    func moveToNextDisplay() -> String? {
        let report = Self.inspect(memory: memory, heading: inFlight.map { ($0.key, $0.target) })
        if let failure = report.failure { return failure }
        let screens = NSScreen.screens
        guard screens.count > 1 else { return "Only one display" }
        guard let window = report.window, let application = report.application, let key = report.key,
            let frame = report.appKitFrame, let primary = screens.first?.frame,
            let index = PlacementGeometry.screenIndex(holding: frame, in: screens.map(\.frame)),
            let next = PlacementGeometry.nextScreenIndex(after: index, in: screens.map(\.frame))
        else { return "No window to place" }
        let area = screens[next].visibleFrame
        let target = PlacementGeometry.relocated(frame, from: screens[index].visibleFrame, to: area)
        memory.forget(key)
        let generation = mover.nextGeneration()
        inFlight = InFlight(key: key, target: target, generation: generation)
        let job = WindowMover.Job(
            window: window, application: application, target: target, previous: frame.size, area: area, bounds: area,
            primary: primary, glides: false, generation: generation, name: "next display")
        mover.run(job) { [weak self] outcome in
            guard let self else { return }
            if self.inFlight?.generation == generation { self.inFlight = nil }
            if let failure = outcome.failure {
                placerLog.info("next display failed: \(failure, privacy: .public)")
            }
        }
        return nil
    }

    // MARK: Accessibility

    nonisolated static func milliseconds(since start: UInt64) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }
    nonisolated static let notResponding = "App isn’t responding"

    /// The window's frame, position and size in one round trip, AppKit coordinates.
    nonisolated static func readFrame(_ window: AXUIElement, primary: CGRect) -> CGRect? {
        let read = attributes(window, [kAXPositionAttribute, kAXSizeAttribute])
        guard let origin = read.values[0].flatMap(point), let size = read.values[1].flatMap(size) else { return nil }
        return PlacementGeometry.appKitRect(fromAccessibility: CGRect(origin: origin, size: size), primary: primary)
    }

    /// The focused window, else the main window. A minimised one is returned too, so the HUD can say so. An app that
    /// does not answer in time is not asked again.
    static func frontWindow(of application: AXUIElement) -> (window: AXUIElement?, timedOut: Bool) {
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
    nonisolated static func attributes(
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
    nonisolated static func set(_ element: AXUIElement, _ name: String, _ value: CFTypeRef) -> AXError {
        AXUIElementSetAttributeValue(element, name as CFString, value)
    }

    nonisolated static func setPosition(_ window: AXUIElement, _ origin: CGPoint) -> AXError {
        var origin = origin
        guard let value = AXValueCreate(.cgPoint, &origin) else { return .failure }
        return set(window, kAXPositionAttribute, value)
    }

    nonisolated static func setSize(_ window: AXUIElement, _ size: CGSize) -> AXError {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return .failure }
        return set(window, kAXSizeAttribute, value)
    }

    nonisolated static func string(_ value: CFTypeRef) -> String? {
        guard CFGetTypeID(value) == CFStringGetTypeID() else { return nil }
        return unsafeDowncast(value, to: CFString.self) as String
    }

    nonisolated static func bool(_ value: CFTypeRef) -> Bool? {
        guard CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return CFBooleanGetValue(unsafeDowncast(value, to: CFBoolean.self))
    }

    nonisolated static func point(_ value: CFTypeRef) -> CGPoint? {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgPoint, &point) ? point : nil
    }

    nonisolated static func size(_ value: CFTypeRef) -> CGSize? {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgSize, &size) ? size : nil
    }
}

/// Moves windows off the main thread, one at a time, on its own serial queue: a glide of whole-point frames at
/// `WindowGlide.rate`, then the exact placement. A newer move supersedes the one running: that one stops at its next
/// step, and the newer one starts from wherever the window is then.
final class WindowMover: Sendable {
    struct Job: @unchecked Sendable {
        var window: AXUIElement
        var application: AXUIElement
        /// AppKit coordinates.
        var target: CGRect
        /// The window's size before, to tell a window the app kept at its own size from one that resizes later.
        var previous: CGSize
        /// The visible frame a window the app would not resize is kept inside; nil for a restore (exact frame).
        var area: CGRect?
        /// The visible frame of the screen the window goes to: the glide's overshoot never carries it past.
        var bounds: CGRect
        var primary: CGRect
        var glides: Bool
        var generation: Int
        /// The choice, for the log.
        var name: String
    }

    struct Outcome: Sendable {
        /// The frame the window took, AppKit coordinates; nil when it could not be read back.
        var frame: CGRect?
        var failure: String?
        /// A newer move took over before this one finished.
        var superseded = false
    }

    private let queue = DispatchQueue(label: "edgewise.windows", qos: .userInteractive)
    private let latest = Mutex(0)

    /// The number of a new move; every move with a lower number stops.
    func nextGeneration() -> Int {
        latest.withLock { value in
            value += 1
            return value
        }
    }

    private func isCurrent(_ generation: Int) -> Bool { latest.withLock { $0 == generation } }

    func run(_ job: Job, finished: @escaping @MainActor @Sendable (Outcome) -> Void) {
        queue.async { [self] in
            let outcome = perform(job)
            DispatchQueue.main.async { MainActor.assumeIsolated { finished(outcome) } }
        }
    }

    private func perform(_ job: Job) -> Outcome {
        guard isCurrent(job.generation) else { return Outcome(superseded: true) }
        let started = DispatchTime.now().uptimeNanoseconds
        // With enhanced user interface on (assistive apps turn it on in browsers and Electron apps), an app animates
        // every frame change and drops some of them. It is off while the window moves, then back as it was.
        var value: CFTypeRef?
        let asked = AXUIElementCopyAttributeValue(job.application, "AXEnhancedUserInterface" as CFString, &value)
        if asked == .cannotComplete {
            placerLog.info("\(job.name, privacy: .public): enhanced interface timed out")
            return Outcome(failure: WindowPlacer.notResponding)
        }
        let enhanced = asked == .success && value.flatMap(WindowPlacer.bool) == true
        if enhanced { WindowPlacer.set(job.application, "AXEnhancedUserInterface", kCFBooleanFalse) }
        defer { if enhanced { WindowPlacer.set(job.application, "AXEnhancedUserInterface", kCFBooleanTrue) } }

        let glide = job.glides ? self.glide(job) : nil
        if glide?.superseded == true {
            log(job, started: started, glide: glide, detail: "superseded")
            return Outcome(superseded: true)
        }
        let outcome = Self.place(job)
        log(job, started: started, glide: glide, detail: outcome.detail + (outcome.failure.map { "; \($0)" } ?? ""))
        return Outcome(frame: outcome.frame, failure: outcome.failure)
    }

    private struct GlideReport {
        var steps = 0
        var worstMilliseconds = 0.0
        var fellBack = false
        var superseded = false
    }

    /// Every step but the last (the exact placement sets that one), each at its time. Stops early, leaving the jump
    /// to the end to `place`, when a step fails or is too slow, or when a newer move supersedes this one.
    private func glide(_ job: Job) -> GlideReport {
        var report = GlideReport()
        guard let start = WindowPlacer.readFrame(job.window, primary: job.primary) else {
            report.fellBack = true
            return report
        }
        let steps = WindowGlide.steps(from: start, to: job.target, within: job.bounds)
        let clock = DispatchTime.now().uptimeNanoseconds
        var last = start
        for step in steps.dropLast() {
            guard isCurrent(job.generation) else {
                report.superseded = true
                return report
            }
            let due = clock + UInt64(step.time * 1_000_000_000)
            let now = DispatchTime.now().uptimeNanoseconds
            if due > now { Thread.sleep(forTimeInterval: Double(due - now) / 1_000_000_000) }
            let stepStarted = DispatchTime.now().uptimeNanoseconds
            let rect = PlacementGeometry.accessibilityRect(fromAppKit: step.frame, primary: job.primary)
            let calls: [() -> AXError] =
                WindowGlide.positionFirst(from: last, to: step.frame)
                ? [{ WindowPlacer.setPosition(job.window, rect.origin) }, { WindowPlacer.setSize(job.window, rect.size) }]
                : [{ WindowPlacer.setSize(job.window, rect.size) }, { WindowPlacer.setPosition(job.window, rect.origin) }]
            let succeeded = calls.allSatisfy { $0() == .success }
            let milliseconds = WindowPlacer.milliseconds(since: stepStarted)
            report.steps += 1
            report.worstMilliseconds = max(report.worstMilliseconds, milliseconds)
            if !succeeded || milliseconds > WindowGlide.slowStepMilliseconds {
                report.fellBack = true
                return report
            }
            last = step.frame
        }
        return report
    }

    private func log(_ job: Job, started: UInt64, glide: GlideReport?, detail: String) {
        let milliseconds = WindowPlacer.milliseconds(since: started)
        let motion =
            glide.map {
                String(
                    format: "glide %d steps, worst %.1f ms%@", $0.steps, $0.worstMilliseconds,
                    $0.fellBack ? ", fell back" : "")
            } ?? "no glide"
        let line = "\(job.name) in \(String(format: "%.1f", milliseconds)) ms (\(motion)): \(detail)"
        placerLog.info("\(line, privacy: .public)")
    }

    private struct Placed {
        var frame: CGRect?
        var failure: String?
        /// The calls and their results, for the log.
        var detail: String
    }

    /// Position, size, then position again: moving first keeps a window from being clamped to the screen it leaves,
    /// and some apps adjust the position when the size changes. Then the frame is read back: a window the app kept at
    /// another size (a minimum, size increments, a fixed size) is centred on the target and kept on screen.
    private static func place(_ job: Job) -> Placed {
        let window = job.window
        let target = job.target
        let primary = job.primary
        let rect = PlacementGeometry.accessibilityRect(fromAppKit: target, primary: primary)
        let calls: [(name: String, call: () -> AXError)] = [
            ("position", { WindowPlacer.setPosition(window, rect.origin) }),
            ("size", { WindowPlacer.setSize(window, rect.size) }),
            ("position", { WindowPlacer.setPosition(window, rect.origin) }),
        ]
        var results: [AXError] = []
        var detail: [String] = []
        for (name, call) in calls {
            let result = call()
            results.append(result)
            detail.append("\(name) \(result.rawValue)")
            // Timed out: the app is busy, and every further call would wait as long again.
            if result == .cannotComplete {
                return Placed(failure: WindowPlacer.notResponding, detail: detail.joined(separator: ", "))
            }
        }
        if results[0] != .success && results[2] != .success {
            return Placed(failure: "This window can’t be moved", detail: detail.joined(separator: ", "))
        }
        var frame = WindowPlacer.readFrame(window, primary: primary)
        // Kept at another size: the app refused the size, or took a size of its own. A window still at its old size
        // after an accepted change is one that resizes later; moving it now would put it off centre.
        func differs(_ a: CGSize, _ b: CGSize) -> Bool { abs(a.width - b.width) > 1 || abs(a.height - b.height) > 1 }
        if let area = job.area, let actual = frame, differs(actual.size, target.size),
            results[1] != .success || differs(actual.size, job.previous)
        {
            let fitted = PlacementGeometry.fitted(actual.size, to: target, in: area)
            if !PlacementGeometry.matches(fitted, actual, tolerance: 1) {
                let origin = PlacementGeometry.accessibilityRect(fromAppKit: fitted, primary: primary).origin
                let moved = WindowPlacer.setPosition(window, origin)
                detail.append("kept at \(Int(actual.width)) x \(Int(actual.height)), centred: \(moved.rawValue)")
                frame = moved == .success ? (WindowPlacer.readFrame(window, primary: primary) ?? fitted) : actual
            }
        }
        return Placed(frame: frame, failure: nil, detail: detail.joined(separator: ", "))
    }
}
