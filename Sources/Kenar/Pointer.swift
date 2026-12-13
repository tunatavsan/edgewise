import AppKit
import CoreGraphics
import Foundation

/// Keeps the pointer still while a finger slides along an edge. The pointer must never stay frozen: it is released
/// when the slide ends, by the engine's watchdog, on quit (termination signals go through the normal quit path), at
/// exit, and unconditionally at launch, since a crash runs no handler and the next launch repairs it.
enum Pointer {
    nonisolated(unsafe) private static var frozen = false
    nonisolated(unsafe) private static var signalSources: [DispatchSourceSignal] = []
    private static let lock = NSLock()

    static var isFrozen: Bool { lock.withLock { frozen } }

    /// Holds the pointer still. With `point`, first puts it back there: where it was when the finger touched down,
    /// so the millimetres a slide needs before it is recognised leave no trace.
    static func freeze(returningTo point: CGPoint? = nil) {
        lock.withLock {
            guard !frozen else { return }
            frozen = true
            if let point { CGWarpMouseCursorPosition(point) }
            CGAssociateMouseAndMouseCursorPosition(0)
        }
    }

    /// Puts a free pointer back where a gesture found it (after a bottom-edge flick, which can only be told from a
    /// pointer move once the finger lifts).
    static func putBack(_ point: CGPoint) {
        lock.withLock {
            guard !frozen else { return }
            CGWarpMouseCursorPosition(point)
            // A warp holds back local mouse events for a moment; associating again ends that at once.
            CGAssociateMouseAndMouseCursorPosition(1)
        }
    }

    /// Where the pointer is now, in global display coordinates (the space the warp takes).
    static var location: CGPoint? { CGEvent(source: nil)?.location }

    static func release() {
        lock.withLock {
            frozen = false
            CGAssociateMouseAndMouseCursorPosition(1)
        }
    }

    nonisolated(unsafe) private static var crashHandlersInstalled = false

    /// On a fatal signal, frees the pointer and re-raises the signal so the crash report (and the crash counting)
    /// still happen. Best effort: CGAssociateMouseAndMouseCursorPosition is not async-signal-safe; this runs only on
    /// the way down, when the alternative is a pointer left dissociated.
    private static func installCrashHandlers() {
        guard !crashHandlersInstalled else { return }
        crashHandlersInstalled = true
        for code in [SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGFPE] {
            var action = sigaction()
            action.__sigaction_u.__sa_handler = { sig in
                CGAssociateMouseAndMouseCursorPosition(1)
                raise(sig)
            }
            sigemptyset(&action.sa_mask)
            action.sa_flags = SA_RESETHAND
            sigaction(code, &action, nil)
        }
    }

    /// Releases the pointer now and at exit. With `quit`, SIGTERM, SIGINT and SIGHUP run it on the main queue instead
    /// of killing the process, so a `pkill` quits cleanly and is not counted as a crash.
    static func installSafetyNet(quit: (@MainActor () -> Void)? = nil) {
        CGAssociateMouseAndMouseCursorPosition(1)
        atexit { CGAssociateMouseAndMouseCursorPosition(1) }
        installCrashHandlers()
        guard let quit else { return }
        for code in [SIGTERM, SIGINT, SIGHUP] {
            signal(code, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: code, queue: .main)
            source.setEventHandler {
                release()
                MainActor.assumeIsolated { quit() }
            }
            source.resume()
            signalSources.append(source)
        }
    }
}
