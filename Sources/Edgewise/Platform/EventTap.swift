import ApplicationServices
@preconcurrency import CoreFoundation
import CoreGraphics
import Foundation
import Synchronization
import os

private let tapLog = Logger(subsystem: "com.tavsan.edgewise", category: "taps")

/// A session event tap that looks after itself on its own thread, so a busy main thread never holds up an event:
///
/// - it is built only once Accessibility is granted, and watched for off the main thread: the system's
///   accessibility-change notification wakes it at once, a once-a-second check backs that up;
/// - when the permission is revoked, or the system left the tap disabled, it is taken down and built again when the
///   permission is back (a revoked permission leaves a dead tap, and an ad-hoc rebuild invalidates the grant);
/// - `tapDisabledByTimeout` and `tapDisabledByUserInput` re-enable it at once.
///
/// The handler runs on the tap's thread and must not wait for the main thread. It returns true to swallow the event.
final class EventTap: @unchecked Sendable {
    typealias Handler = @Sendable (CGEventType, CGEvent) -> Bool

    private let name: String
    private let mask: CGEventMask
    private let handler: Handler

    private struct State {
        var generation = 0
        var started = false
        var active = false
        var runLoop: CFRunLoop?
    }
    private let state = Mutex<State>(State())

    init(name: String, types: [CGEventType], handler: @escaping Handler) {
        self.name = name
        self.mask = types.reduce(0) { $0 | (CGEventMask(1) << $1.rawValue) }
        self.handler = handler
    }

    /// The tap exists and is enabled.
    var isActive: Bool { state.withLock { $0.active } }

    func start() {
        let generation = state.withLock { current -> Int? in
            guard !current.started else { return nil }
            current.started = true
            current.generation += 1
            return current.generation
        }
        guard let generation else { return }
        let run = Run(owner: self, generation: generation)
        let thread = Thread { run.main() }
        thread.name = "Edgewise tap: \(name)"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func stop() {
        let loop = state.withLock { current -> CFRunLoop? in
            current.generation += 1
            current.started = false
            current.active = false
            defer { current.runLoop = nil }
            return current.runLoop
        }
        if let loop { CFRunLoopStop(loop) }
    }

    fileprivate func isCurrent(_ generation: Int) -> Bool { state.withLock { $0.generation == generation } }

    fileprivate func publish(active: Bool, loop: CFRunLoop?, generation: Int) {
        state.withLock { current in
            guard current.generation == generation else { return }
            current.active = active
            if let loop { current.runLoop = loop }
        }
    }

    /// One thread's life; its own port and source, so a stop followed by a start never share state.
    fileprivate final class Run: @unchecked Sendable {
        let owner: EventTap
        let generation: Int
        var port: CFMachPort?
        var source: CFRunLoopSource?
        var tick = 0
        var told = false

        init(owner: EventTap, generation: Int) {
            self.owner = owner
            self.generation = generation
        }

        func main() {
            guard let loop = CFRunLoopGetCurrent() else { return }
            owner.publish(active: false, loop: loop, generation: generation)
            // The timer keeps the run loop alive when there is no tap yet, and is the backup check.
            let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + 0.05, 1, 0, 0) { [self] _ in
                tend()
            }
            CFRunLoopAddTimer(loop, timer, .commonModes)
            let observer = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: nil
            ) { [self] _ in
                CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { self.tend() }
                CFRunLoopWakeUp(loop)
            }
            CFRunLoopRun()
            DistributedNotificationCenter.default().removeObserver(observer)
            CFRunLoopTimerInvalidate(timer)
            teardown()
        }

        func tend() {
            guard owner.isCurrent(generation) else {
                CFRunLoopStop(CFRunLoopGetCurrent())
                return
            }
            tick += 1
            if let port {
                if !CGEvent.tapIsEnabled(tap: port) {
                    CGEvent.tapEnable(tap: port, enable: true)
                    if !CGEvent.tapIsEnabled(tap: port) || !AXIsProcessTrusted() {
                        tapLog.notice("\(self.owner.name, privacy: .public): tap lost, rebuilding")
                        teardown()
                    }
                } else if tick % 5 == 0, !AXIsProcessTrusted() {
                    tapLog.notice("\(self.owner.name, privacy: .public): Accessibility revoked")
                    teardown()
                }
            }
            if port == nil, AXIsProcessTrusted() { build() }
            if port == nil, !told {
                told = true
                tapLog.notice("\(self.owner.name, privacy: .public): waiting for Accessibility")
            }
        }

        private func build() {
            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            guard
                let tap = CGEvent.tapCreate(
                    tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                    eventsOfInterest: owner.mask, callback: eventTapCallback, userInfo: userInfo),
                let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
            else { return }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            port = tap
            self.source = source
            told = false
            owner.publish(active: true, loop: nil, generation: generation)
            tapLog.notice("\(self.owner.name, privacy: .public): on")
        }

        func teardown() {
            if let source { CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes) }
            if let port {
                CGEvent.tapEnable(tap: port, enable: false)
                CFMachPortInvalidate(port)
            }
            port = nil
            source = nil
            owner.publish(active: false, loop: nil, generation: generation)
        }

        func dispatch(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let port { CGEvent.tapEnable(tap: port, enable: true) }
                tapLog.notice("\(self.owner.name, privacy: .public): re-enabled after \(type.rawValue, privacy: .public)")
                return Unmanaged.passUnretained(event)
            }
            let swallow = autoreleasepool { owner.handler(type, event) }
            return swallow ? nil : Unmanaged.passUnretained(event)
        }
    }
}

private let eventTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    return Unmanaged<EventTap.Run>.fromOpaque(userInfo).takeUnretainedValue().dispatch(type, event)
}
