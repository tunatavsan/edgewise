import AppKit
import os

/// The app's lifecycle: the pointer's safety net, the engine, reopening the window, and a quit that puts everything
/// back.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let log = Logger(subsystem: "com.tavsan.edgewise", category: "app")
    private var engine: Engine?
    private var replied = false

    /// Another process with this bundle identifier runs already (a second copy would act on every gesture twice).
    /// A build run from outside an app bundle has no identifier and is never stopped by this.
    static func anotherInstanceIsRunning() -> Bool {
        guard let identifier = Bundle.main.bundleIdentifier else { return false }
        let mine = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter {
            $0.processIdentifier != mine && !$0.isTerminated
        }
        guard let other = others.first else { return false }
        log.notice("Edgewise already runs as process \(other.processIdentifier, privacy: .public); this copy exits")
        return true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // First: whatever happens next, the pointer can never stay frozen.
        Pointer.installSafetyNet { NSApp.terminate(nil) }
        let engine = Engine()
        self.engine = engine
        engine.launch()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let engine else { return .terminateNow }
        engine.shutDown { [weak self] in self?.reply() }
        return .terminateLater
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Self.log.notice("reopen (visible windows: \(flag, privacy: .public))")
        engine?.openMainWindow()
        return true
    }

    private func reply() {
        guard !replied else { return }
        replied = true
        NSApp.reply(toApplicationShouldTerminate: true)
    }
}
