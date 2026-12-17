import AppKit
import CoreGraphics
import Foundation
import Synchronization
import os

private let pointerLog = Logger(subsystem: "com.tavsan.edgewise", category: "pointer")

/// Keeps the pointer still while a finger slides along an edge. It must never stay frozen, so it is released: when
/// the slide ends, at launch, at exit, on SIGTERM/SIGINT/SIGHUP, on a crash signal, and by a watchdog when touch
/// frames stop arriving while it is frozen.
///
/// The CoreGraphics calls run on one private serial queue and apply the state wanted at that moment ("frozen or not"),
/// so a quick freeze then release can never leave the pointer dissociated, and the touch thread never waits on them.
enum Pointer {
    private struct State {
        var frozen = false
        var landing: CGPoint?
        var watchdog: DispatchSourceTimer?
    }

    private static let state = Mutex<State>(State())
    private static let queue = DispatchQueue(label: "edgewise.pointer", qos: .userInteractive)
    /// Whether the pointer may be dissociated right now: set before CoreGraphics is told to hold it, cleared after it
    /// is handed back. Lock-free, so the crash handler can read it.
    private static let dissociated = Atomic<Bool>(false)
    /// Set by the first crash signal, so the window server is called at most once on the way down.
    private static let crashing = Atomic<Bool>(false)
    /// Uptime in nanoseconds of the last touch frame; written by the touch callback.
    private static let lastFrame = Atomic<UInt64>(0)
    /// How long frames may stay away while frozen before the pointer is handed back.
    static let watchdogSeconds = 0.3

    static var isFrozen: Bool { state.withLock { $0.frozen } }

    /// The touch callback calls this for every frame; it is one atomic store.
    static func frameArrived() {
        lastFrame.store(DispatchTime.now().uptimeNanoseconds, ordering: .relaxed)
    }

    /// Where the pointer is now, in global display coordinates (the space a warp takes).
    static var location: CGPoint? { CGEvent(source: nil)?.location }

    /// Remembers where the pointer is, for a finger that just landed: a slide needs a few millimetres before it is
    /// recognised, and the pointer moved meanwhile; `landing` is where to put it back.
    static func rememberLanding() {
        let point = location
        state.withLock { $0.landing = point }
    }

    static var landing: CGPoint? { state.withLock { $0.landing } }

    /// Holds the pointer still. With `point`, first puts it back there.
    static func freeze(returningTo point: CGPoint? = nil) {
        frameArrived()
        state.withLock { current in
            guard !current.frozen else { return }
            current.frozen = true
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
            timer.setEventHandler { watchdogTick() }
            timer.resume()
            current.watchdog = timer
        }
        queue.async {
            if let point { CGWarpMouseCursorPosition(point) }
            apply()
        }
    }

    /// Puts a free pointer back where a gesture found it (after a bottom-edge flick, which can only be told from a
    /// pointer move once the finger lifts). Does nothing while frozen.
    static func warp(to point: CGPoint) {
        queue.async {
            guard !isFrozen else { return }
            CGWarpMouseCursorPosition(point)
            // A warp holds back local mouse events for a moment; associating again ends that at once.
            CGAssociateMouseAndMouseCursorPosition(1)
            dissociated.store(false, ordering: .sequentiallyConsistent)
        }
    }

    /// Hands the pointer back.
    static func release() {
        endFreeze()
        queue.async { apply() }
    }

    /// Hands the pointer back on the calling thread, for exit paths that cannot wait for the queue.
    static func releaseNow() {
        endFreeze()
        CGAssociateMouseAndMouseCursorPosition(1)
        dissociated.store(false, ordering: .sequentiallyConsistent)
    }

    /// `--release`: a safety valve for a pointer a previous run left dissociated.
    static func runRelease() -> Never {
        CGAssociateMouseAndMouseCursorPosition(1)
        CGDisplayShowCursor(CGMainDisplayID())
        print("pointer released")
        exit(0)
    }

    // MARK: Internals

    private static func endFreeze() {
        state.withLock { current in
            current.frozen = false
            current.watchdog?.cancel()
            current.watchdog = nil
        }
    }

    /// Applies what is wanted now; runs on the queue.
    private static func apply() {
        if isFrozen {
            dissociated.store(true, ordering: .sequentiallyConsistent)
            CGAssociateMouseAndMouseCursorPosition(0)
        } else {
            CGAssociateMouseAndMouseCursorPosition(1)
            dissociated.store(false, ordering: .sequentiallyConsistent)
        }
    }

    private static func watchdogTick() {
        guard isFrozen else { return }
        let silent = Double(DispatchTime.now().uptimeNanoseconds &- lastFrame.load(ordering: .relaxed)) / 1e9
        guard silent > watchdogSeconds else { return }
        pointerLog.error("touch frames stopped for \(silent, privacy: .public) s with the pointer frozen: released")
        endFreeze()
        apply()
    }

    // MARK: Safety net

    private static let installed = Atomic<Bool>(false)
    nonisolated(unsafe) private static var signalSources: [DispatchSourceSignal] = []

    /// Releases the pointer now and arranges for it to be released at exit, on termination signals and on crash
    /// signals. With `quit`, SIGTERM, SIGINT and SIGHUP call it (on the main queue) instead of ending the process, so
    /// a `pkill` quits cleanly; if the main thread does not get there within two seconds the process exits anyway.
    static func installSafetyNet(quit: (@MainActor @Sendable () -> Void)? = nil) {
        guard !installed.exchange(true, ordering: .sequentiallyConsistent) else { return }
        CGAssociateMouseAndMouseCursorPosition(1)
        atexit { CGAssociateMouseAndMouseCursorPosition(1) }
        installCrashHandlers()
        for code in [SIGTERM, SIGINT, SIGHUP] {
            signal(code, SIG_IGN)
            // On the private queue, never the main one: a stuck main thread must not keep the pointer frozen.
            let source = DispatchSource.makeSignalSource(signal: code, queue: queue)
            source.setEventHandler {
                releaseNow()
                guard let quit else {
                    signal(code, SIG_DFL)
                    raise(code)
                    return
                }
                DispatchQueue.main.async { MainActor.assumeIsolated { quit() } }
                queue.asyncAfter(deadline: .now() + 2) { exit(0) }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    /// On a fatal signal, frees the pointer and re-raises the signal so the process dies and the crash report still
    /// happens. Darwin ignores SA_RESETHAND for SIGTRAP and SIGILL, and a Swift trap is SIGTRAP: the handler puts the
    /// default action back itself, or the re-raise would land in it again forever (the process spinning, calling the
    /// window server on every pass, the whole Mac stalling). The window server call is not async-signal-safe and can
    /// block in a crashing process, so it is made at most once and only while the pointer may be held. The alternate
    /// stack is the main thread's (signal stacks are per thread): a stack overflow elsewhere skips it.
    private static func installCrashHandlers() {
        let size = 64 * 1024
        var stack = stack_t(ss_sp: UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16), ss_size: size, ss_flags: 0)
        sigaltstack(&stack, nil)
        for code in [SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGFPE] {
            var action = sigaction()
            action.__sigaction_u.__sa_handler = { signalNumber in
                signal(signalNumber, SIG_DFL)
                if !Pointer.crashing.exchange(true, ordering: .sequentiallyConsistent),
                    Pointer.dissociated.load(ordering: .sequentiallyConsistent) {
                    CGAssociateMouseAndMouseCursorPosition(1)
                }
                raise(signalNumber)
            }
            sigemptyset(&action.sa_mask)
            action.sa_flags = SA_RESETHAND | SA_ONSTACK
            sigaction(code, &action, nil)
        }
    }
}
