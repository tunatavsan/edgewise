import AppKit
import Synchronization

/// While a calibration step runs, the Kenar window floats above every other window and a click that lands outside it
/// is held back. The steps ask for taps, clicks and drags on the trackpad; each one landed on whatever window was
/// under the pointer, which then took Kenar's place in front (2026-12-14). The touches are still recorded: they come
/// from the trackpad itself, not from the clicks.
@MainActor enum CalibrationShield {
    /// The window's frame in global display coordinates (origin at the top left) and when the calibration last
    /// ticked, read on the click guard's thread; nil while no calibration runs. Clicks are held back only while the
    /// calibration keeps ticking: a stalled main thread lets every click through again.
    nonisolated private static let shield = Mutex<(frame: CGRect, beat: TimeInterval)?>(nil)
    private static weak var window: NSWindow?
    private static var observers: [any NSObjectProtocol] = []

    static var isUp: Bool { shield.withLock { $0 != nil } }

    /// Floats the Kenar window and starts holding back clicks outside it.
    static func raise() {
        guard let window = NSApp.windows.first(where: { $0.title == "Kenar" && $0.styleMask.contains(.titled) })
        else { return }
        self.window = window
        window.level = .floating
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        update()
        guard observers.isEmpty else { return }
        for name in [
            NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
        ] {
            observers.append(
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { _ in
                    MainActor.assumeIsolated { update() }
                })
        }
    }

    /// Puts the window back among the others and lets every click through again.
    static func lower() {
        window?.level = .normal
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        shield.withLock { $0 = nil }
    }

    /// The calibration is still running: keeps the shield up for another second.
    static func beat() {
        shield.withLock { $0?.beat = ProcessInfo.processInfo.systemUptime }
    }

    private static func update() {
        // A window out of sight (minimised) shields nothing: every click would be held back.
        guard let window, window.isVisible, !window.isMiniaturized, let primary = NSScreen.screens.first else {
            shield.withLock { $0 = nil }
            return
        }
        let frame = window.frame
        let rect = CGRect(x: frame.minX, y: primary.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
        shield.withLock { $0 = (rect, ProcessInfo.processInfo.systemUptime) }
    }

    /// Click guard thread: whether a press at `point` (global, top-left origin) is held back.
    nonisolated static func holds(_ point: CGPoint) -> Bool {
        shield.withLock { current in
            guard let current, ProcessInfo.processInfo.systemUptime - current.beat < 1 else { return false }
            return !current.frame.contains(point)
        }
    }
}
