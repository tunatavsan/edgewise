import AppKit
import Synchronization

/// While a calibration step runs, the Edgewise window floats above every other window and a click that lands outside it
/// is held back. The steps ask for taps, clicks and drags on the trackpad; each one landed on whatever window was
/// under the pointer, which then took Edgewise's place in front. The touches are still recorded: they come from the
/// trackpad itself, not from the clicks.
///
/// It always fails open: clicks are held back only while the main thread has beaten in the last second (a timer on
/// the main run loop does it every 0.2 s), so a stalled main thread, a window that vanished or a forgotten `lower()`
/// can never keep a click from the rest of the Mac for more than a second. The tap exists only while the shield is up.
@MainActor final class CalibrationShield {
    /// What the tap thread reads: the window's frame in global display coordinates (origin at the top left) and when
    /// the main thread last beat.
    private struct Shape: Sendable {
        var frame: CGRect
        var beat: TimeInterval
    }

    private final class Core: @unchecked Sendable {
        let shape = Mutex<Shape?>(nil)
        /// Buttons whose press was held back, so their release is too (tap thread only).
        var shielded: Set<CGEventType.RawValue> = []
        static let failOpenSeconds = 1.0

        func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
            switch type {
            case .leftMouseDown, .rightMouseDown, .otherMouseDown:
                let now = ProcessInfo.processInfo.systemUptime
                let point = event.location
                let hold = shape.withLock { current -> Bool in
                    guard let current, now - current.beat < Self.failOpenSeconds else { return false }
                    return !current.frame.contains(point)
                }
                if hold { shielded.insert(type.rawValue) }
                return hold
            case .leftMouseUp:
                return shielded.remove(CGEventType.leftMouseDown.rawValue) != nil
            case .rightMouseUp:
                return shielded.remove(CGEventType.rightMouseDown.rawValue) != nil
            case .otherMouseUp:
                return shielded.remove(CGEventType.otherMouseDown.rawValue) != nil
            default:
                return false
            }
        }
    }

    private let core = Core()
    private var tap: EventTap?
    private weak var window: NSWindow?
    private var observers: [any NSObjectProtocol] = []
    private var heartbeat: Timer?

    var isUp: Bool { core.shape.withLock { $0 != nil } }

    init() {}

    /// Floats `window` and starts holding back clicks outside it.
    func raise(around window: NSWindow) {
        self.window = window
        window.level = .floating
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        update()
        if tap == nil {
            let core = core
            let created = EventTap(
                name: "calibration shield",
                types: [
                    .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
                ]
            ) { type, event in core.handle(type, event) }
            created.start()
            tap = created
        }
        if heartbeat == nil {
            heartbeat = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.beat() }
            }
        }
        guard observers.isEmpty else { return }
        for name in [
            NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
        ] {
            observers.append(
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.update() }
                })
        }
    }

    /// Puts the window back among the others and lets every click through again.
    func lower() {
        window?.level = .normal
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        heartbeat?.invalidate()
        heartbeat = nil
        core.shape.withLock { $0 = nil }
        tap?.stop()
        tap = nil
    }

    /// Shows the main thread is alive: the shield holds clicks back for another second.
    private func beat() {
        update()
    }

    private func update() {
        // A window out of sight (minimised) shields nothing: every click would be held back.
        guard let window, window.isVisible, !window.isMiniaturized, let primary = NSScreen.screens.first else {
            core.shape.withLock { $0 = nil }
            return
        }
        let frame = window.frame
        let rect = CGRect(x: frame.minX, y: primary.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
        core.shape.withLock { $0 = Shape(frame: rect, beat: ProcessInfo.processInfo.systemUptime) }
    }
}
