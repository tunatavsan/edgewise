import AppKit
import ApplicationServices
import Carbon.HIToolbox
import EdgewiseCore
import os

private let actionLog = Logger(subsystem: "com.tavsan.edgewise", category: "actions")

/// How one system action would be carried out on this Mac. Chosen without doing anything: private symbols are only
/// looked up (`dlsym`), so `--devices` can say what would happen and a missing symbol falls back to something else.
enum SystemActionRoute: Equatable, Sendable {
    /// A Dock notification through CoreDock's private `CoreDockSendNotification`. No permission.
    case coreDock(notification: String)
    /// Open an Apple app that does it (Mission Control, Apps, Screenshot). No permission.
    case openBundle(path: String)
    /// The login framework's private `SACLockScreenImmediate`. No permission.
    case lockSymbol
    /// `pmset displaysleepnow`: locks when the Mac asks for a password after the display sleeps.
    case displaySleep
    case openApp(bundleID: String)
    /// `/usr/bin/shortcuts run`, in the background. No permission.
    case shortcutsCommand(name: String)
    /// `shortcuts://` URL: brings Shortcuts forward.
    case shortcutsURL(name: String)
    /// A posted keyboard shortcut: needs Accessibility, which is present.
    case keys(display: String)
    /// A system shortcut as set in Keyboard Shortcuts, posted so the system does the rest (a screenshot of an area,
    /// Spotlight, a Space): needs Accessibility, which is present.
    case systemKeys(SystemHotKey)
    /// The window in front, through the Accessibility API, by `WindowPlacer`.
    case window(WindowCommand)
    /// `NSRunningApplication.hide()` on the app in front. No permission.
    case hideFrontApp
    /// The menu bar's clock pressed through the Accessibility API, which opens Notification Center.
    case menuBarClock(owner: String)
    case unavailable(reason: String)

    var summary: String {
        switch self {
        case .coreDock(let name): "CoreDock notification \(name) (no permission)"
        case .openBundle(let path): "open \(path) (no permission)"
        case .lockSymbol: "SACLockScreenImmediate (no permission)"
        case .displaySleep: "pmset displaysleepnow (no permission; locks if a password is required)"
        case .openApp(let id): "open app \(id) (no permission)"
        case .shortcutsCommand: "shortcuts run (no permission)"
        case .shortcutsURL: "shortcuts:// URL (no permission; brings Shortcuts forward)"
        case .keys(let display): "post \(display) (needs Accessibility; granted)"
        case .systemKeys(let key):
            "post \(key.display)\(key.id.map { ", Keyboard Shortcuts entry \($0)" } ?? "")"
                + " (needs Accessibility; granted)"
        case .window(let command): command.summary
        case .hideFrontApp: "hide the app in front (no permission)"
        case .menuBarClock(let owner): "press the menu bar clock held by \(owner) (needs Accessibility; granted)"
        case .unavailable(let reason): "unavailable: \(reason)"
        }
    }

    // MARK: Private symbols

    private static let coreDockSend: (@convention(c) (CFString, Int32) -> Int32)? = {
        let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY)
        guard let pointer = handle.flatMap({ dlsym($0, "CoreDockSendNotification") }) else { return nil }
        return unsafeBitCast(pointer, to: (@convention(c) (CFString, Int32) -> Int32).self)
    }()

    private static let lockScreen: (@convention(c) () -> Int32)? = {
        let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY)
        guard let pointer = handle.flatMap({ dlsym($0, "SACLockScreenImmediate") }) else { return nil }
        return unsafeBitCast(pointer, to: (@convention(c) () -> Int32).self)
    }()

    static var coreDockResolved: Bool { coreDockSend != nil }
    static var lockSymbolResolved: Bool { lockScreen != nil }

    /// The Dock notifications the system itself sends for these actions.
    private static func dockNotification(_ action: Action) -> String? {
        switch action {
        case .missionControl: "com.apple.expose.awake"
        case .appExpose: "com.apple.expose.front.awake"
        case .showDesktop: "com.apple.showdesktop.awake"
        case .launchpad: "com.apple.launchpad.toggle"
        default: nil
        }
    }

    private static func firstExisting(_ paths: [String]) -> String? {
        paths.first { FileManager.default.fileExists(atPath: $0) }
    }

    /// The route for `action` on this Mac, preferring ways that need no permission.
    static func resolve(_ action: Action) -> SystemActionRoute {
        switch action {
        case .missionControl, .appExpose, .showDesktop, .launchpad:
            if coreDockSend != nil, let name = dockNotification(action) { return .coreDock(notification: name) }
            // Without the symbol only the actions that exist as app bundles can be opened.
            let bundles: [String]
            switch action {
            case .missionControl: bundles = ["/System/Applications/Mission Control.app"]
            case .launchpad: bundles = ["/System/Applications/Apps.app", "/System/Applications/Launchpad.app"]
            default: bundles = []
            }
            if let path = firstExisting(bundles) { return .openBundle(path: path) }
            return .unavailable(reason: "Not available on this macOS")
        case .lockScreen:
            return lockScreen != nil ? .lockSymbol : .displaySleep
        case .screenshot:
            // The Screenshot app shows the system's own capture toolbar; no screen recording permission needed.
            if let path = firstExisting([
                "/System/Applications/Utilities/Screenshot.app", "/System/Library/CoreServices/Screenshot.app",
            ]) {
                return .openBundle(path: path)
            }
            return .unavailable(reason: "Screenshot app not found")
        case .openApp(let bundleID):
            return .openApp(bundleID: bundleID)
        case .runShortcut(let name):
            if FileManager.default.isExecutableFile(atPath: "/usr/bin/shortcuts") {
                return .shortcutsCommand(name: name)
            }
            return .shortcutsURL(name: name)
        case .keyboardShortcut(let combo):
            return AXIsProcessTrusted() ? .keys(display: combo.display) : .unavailable(reason: "Needs Accessibility")
        case .screenshotArea, .screenshotAreaToClipboard, .spotlight, .previousSpace, .nextSpace, .emojiAndSymbols:
            // The keys as the user has them now: a moved shortcut is pressed where it is, a disabled one not at all.
            guard let key = SystemHotKey.current(for: action, in: SymbolicHotKeys.read()) else {
                return .unavailable(reason: "Not a system action")
            }
            guard key.enabled else { return .unavailable(reason: "Shortcut is off in Keyboard settings") }
            return AXIsProcessTrusted() ? .systemKeys(key) : .unavailable(reason: "Needs Accessibility")
        case .fillOrCenterWindow, .minimizeWindow, .toggleFullScreen, .closeWindow, .moveToNextDisplay:
            guard let command = WindowCommand(action) else { return .unavailable(reason: "Not a window action") }
            return AXIsProcessTrusted() ? .window(command) : .unavailable(reason: "Needs Accessibility")
        case .hideApp:
            return .hideFrontApp
        case .notificationCenter:
            guard AXIsProcessTrusted() else { return .unavailable(reason: "Needs Accessibility") }
            guard let clock = MenuBarClock.find() else { return .unavailable(reason: "No clock in the menu bar") }
            return .menuBarClock(owner: clock.owner)
        case .sleepDisplay:
            return .displaySleep
        case .none, .playPause, .nextTrack, .previousTrack, .skipForward, .skipBackward, .muteToggle:
            return .unavailable(reason: "Not a system action")
        }
    }

    // MARK: Doing it

    /// Carries out the route. Returns nil on success or a short reason. Keyboard shortcuts are not run here: they
    /// need the combo, which `SystemActions` has.
    @MainActor func run() -> String? {
        switch self {
        case .coreDock(let name):
            guard let send = Self.coreDockSend else { return "Not available on this macOS" }
            _ = send(name as CFString, 0)
            return nil
        case .openBundle(let path):
            Self.open(URL(fileURLWithPath: path))
            return nil
        case .lockSymbol:
            guard let lock = Self.lockScreen else { return "Not available on this macOS" }
            _ = lock()
            return nil
        case .displaySleep:
            return Self.launch("/usr/bin/pmset", ["displaysleepnow"])
        case .openApp(let bundleID):
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                return "App not found"
            }
            Self.open(url)
            return nil
        case .shortcutsCommand(let name):
            return Self.launch("/usr/bin/shortcuts", ["run", name])
        case .shortcutsURL(let name):
            var components = URLComponents()
            components.scheme = "shortcuts"
            components.host = "run-shortcut"
            components.queryItems = [URLQueryItem(name: "name", value: name)]
            guard let url = components.url else { return "Bad shortcut name" }
            NSWorkspace.shared.open(url)
            return nil
        case .keys, .window:
            return "Handled by SystemActions"
        case .systemKeys(let key):
            return SystemActions.press(
                keyCode: CGKeyCode(key.keyCode), flags: CGEventFlags(rawValue: key.modifiers), times: 1)
        case .hideFrontApp:
            guard let app = NSWorkspace.shared.frontmostApplication else { return "No app to hide" }
            return app.hide() ? nil : "Can’t hide this app"
        case .menuBarClock:
            return MenuBarClock.press()
        case .unavailable(let reason):
            return reason
        }
    }

    @MainActor private static func open(_ url: URL) {
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { actionLog.error("open failed: \(error.localizedDescription, privacy: .public)") }
        }
    }

    /// Starts a helper without waiting for it.
    private static func launch(_ path: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            return nil
        } catch {
            return "Could not start \(URL(fileURLWithPath: path).lastPathComponent)"
        }
    }
}

/// Carries out the non-media actions and serves the top-edge app switcher.
@MainActor final class SystemActions: SystemActionPerforming {
    /// Running regular apps, most recently activated first (process IDs).
    private var recent: [pid_t] = []
    private var observers: [any NSObjectProtocol] = []
    private let levels: LevelController
    private let placer = WindowPlacer()
    /// Whether window actions glide the window: the top edge's "animate windows" setting, kept by the engine.
    var glidesWindows = true

    init(levels: LevelController) {
        self.levels = levels
        let workspace = NSWorkspace.shared
        recent = workspace.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier)
        if let front = workspace.frontmostApplication, front.activationPolicy == .regular {
            noteActivated(front.processIdentifier)
        }
        let center = workspace.notificationCenter
        observers.append(
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) {
                [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let pid = app?.processIdentifier
                let regular = app?.activationPolicy == .regular
                MainActor.assumeIsolated {
                    if let pid, regular { self?.noteActivated(pid) }
                }
            })
        observers.append(
            center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) {
                [weak self] note in
                let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                    .processIdentifier
                MainActor.assumeIsolated {
                    if let pid { self?.recent.removeAll { $0 == pid } }
                }
            })
    }

    isolated deinit {
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    private func noteActivated(_ pid: pid_t) {
        recent.removeAll { $0 == pid }
        recent.insert(pid, at: 0)
    }

    func perform(_ action: Action) -> String? {
        if case .keyboardShortcut(let combo) = action {
            guard Permissions.isAccessibilityGranted else { return "Needs Accessibility" }
            return Self.press(keyCode: CGKeyCode(combo.keyCode), flags: CGEventFlags(rawValue: combo.modifiers), times: 1)
        }
        let route = SystemActionRoute.resolve(action)
        actionLog.info("\(action.logTitle, privacy: .public): \(route.summary, privacy: .public)")
        if case .window(let command) = route { return placer.perform(command, glide: glidesWindows) }
        return route.run()
    }

    func scrubItems(for mode: TopMode) -> [ScrubHUD.Item] {
        if mode == .outputDevice {
            return levels.audio.outputs().map {
                ScrubHUD.Item(id: $0.uid, title: $0.name, isApp: false, symbol: $0.kind.symbol)
            }
        }
        // Tabs cannot be listed from outside the app: the strip for `.tabs` has no items, only steps.
        guard mode == .appSwitcher else { return [] }
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated
        }
        let byPID = Dictionary(running.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        var ordered: [NSRunningApplication] = []
        var seen = Set<pid_t>()
        // The frontmost first, whatever the activation log says, then the log, then apps never seen activating.
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        for pid in ([front].compactMap { $0 } + recent) + running.map(\.processIdentifier) {
            if let app = byPID[pid], seen.insert(pid).inserted { ordered.append(app) }
        }
        return ordered.map { app in
            ScrubHUD.Item(
                id: app.bundleIdentifier ?? "pid:\(app.processIdentifier)",
                title: app.localizedName ?? app.bundleIdentifier ?? "App", isApp: true)
        }
    }

    func scrubStart(for mode: TopMode, items: [ScrubHUD.Item]) -> Int {
        guard mode == .outputDevice, let current = currentOutputUID else { return 0 }
        return items.firstIndex { $0.id == current } ?? 0
    }

    func placementPlan() -> PlacementPlan { placer.begin() }

    var pendingPlacement: PlacementPlan? { placer.pendingPlan }

    func commitPlacement(
        _ index: Int, animate: Bool, finished: @escaping @MainActor @Sendable (String?) -> Void
    ) -> String? {
        placer.commit(index: index, animate: animate, finished: finished)
    }

    /// The default output's UID, from the cached list.
    private var currentOutputUID: String? {
        guard let device = levels.audio.snapshot()?.device else { return nil }
        return levels.audio.outputs().first { $0.id == device }?.uid
    }

    func commitScrub(_ mode: TopMode, item: ScrubHUD.Item?, steps: Int) -> String? {
        switch mode {
        case .appSwitcher:
            guard let item else { return nil }
            guard
                let app = NSWorkspace.shared.runningApplications.first(where: {
                    ($0.bundleIdentifier ?? "pid:\($0.processIdentifier)") == item.id
                }), let url = app.bundleURL
            else { return "App is not running" }
            // Launch Services brings the app forward; an app that is never frontmost cannot do it with `activate()`.
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
                if let error { actionLog.error("activate failed: \(error.localizedDescription, privacy: .public)") }
            }
            return nil
        case .tabs:
            guard steps != 0 else { return nil }
            guard Permissions.isAccessibilityGranted else { return "Needs Accessibility" }
            var flags = CGEventFlags.maskControl
            if steps < 0 { flags.insert(.maskShift) }
            return Self.press(keyCode: CGKeyCode(kVK_Tab), flags: flags, times: abs(steps))
        case .windowPlacement:
            guard Permissions.isAccessibilityGranted else { return "Needs Accessibility" }
            return placer.commit(index: steps, animate: false)
        case .outputDevice:
            guard let item else { return nil }
            // Choosing the output already in use changes nothing. The switch itself runs on the audio queue and the
            // level display follows it, so the new name appears once it is real.
            if item.id != currentOutputUID { levels.switchOutput(toUID: item.id) }
            return nil
        case .off:
            return nil
        }
    }

    /// Sends a key press `times` times. Needs Accessibility.
    static func press(keyCode: CGKeyCode, flags: CGEventFlags, times: Int) -> String? {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return "Could not send the key" }
        for _ in 0..<times {
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down) else {
                    return "Could not send the key"
                }
                event.flags = flags
                event.post(tap: .cgSessionEventTap)
            }
        }
        return nil
    }
}

extension Action {
    /// The title for the log: the user's shortcut names stay out of it.
    var logTitle: String {
        if case .runShortcut = self { return "Run shortcut" }
        return title
    }
}
