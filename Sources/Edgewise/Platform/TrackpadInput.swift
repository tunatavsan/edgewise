import AppKit
import CoreGraphics
import IOKit
import EdgewiseCore
import Synchronization
import os

private let inputLog = Logger(subsystem: "com.tavsan.edgewise", category: "trackpad")

/// Where the framework's frame callback hands frames: the callback has no context argument, so the one active device
/// is looked up here.
private struct FrameRoute: Sendable {
    let key: UInt
    let deliver: @Sendable (UnsafeRawPointer?, Int, Double) -> Void
}

private let frameRoute = Mutex<FrameRoute?>(nil)

private let touchFrameCallback: MTFrameCallback = { device, data, count, timestamp, _ in
    guard let device, let route = frameRoute.withLock({ $0 }), route.key == UInt(bitPattern: device) else { return 0 }
    Pointer.frameArrived()
    route.deliver(data.map { UnsafeRawPointer($0) }, Int(count), timestamp)
    return 0
}

/// IOKit calls these on the control queue; the iterator must be drained or it never signals again.
private let deviceCallback: IOServiceMatchingCallback = { refcon, iterator in
    while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
    guard let refcon else { return }
    Unmanaged<TrackpadInput>.fromOpaque(refcon).takeUnretainedValue().devicesChanged()
}

/// Reads the real trackpad and keeps itself attached: it picks the built-in pad (never a virtual mirror), watches
/// IOKit for pads arriving and leaving, registers again after wake, unlock and a session switch, and keeps looking
/// when there is no pad yet. Frames go out on one private queue; nothing here waits on the main thread.
final class TrackpadInput: TouchSource, @unchecked Sendable {
    /// All state below the `// control` line is touched only on `control`.
    private let control = DispatchQueue(label: "edgewise.trackpad.control", qos: .userInitiated)
    private let frameQueue = DispatchQueue(label: "edgewise.trackpad.frames", qos: .userInteractive)

    private struct Sink: Sendable {
        let onFrame: @Sendable (Frame, TrackpadInfo) -> Void
        let info: TrackpadInfo
    }
    /// Shared with the frame queue.
    private let sink = Mutex<Sink?>(nil)
    private let problemText = Mutex<String?>(nil)
    /// Consecutive frames whose records failed `isPlausible`.
    private let implausibleRun = Atomic<Int>(0)
    private static let implausibleLimit = 8

    // control
    private var onFrame: (@Sendable (Frame, TrackpadInfo) -> Void)?
    private var onChange: (@MainActor @Sendable (TrackpadInfo?) -> Void)?
    private var onProblem: (@MainActor @Sendable (String) -> Void)?
    private var running = false
    /// The layout check failed: stay off until `start` is called again.
    private var halted = false
    private var attached: Attached?
    private var lastPublished: TrackpadInfo??
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []
    private var pendingRefresh: DispatchWorkItem?
    private var retryTimer: DispatchSourceTimer?

    private struct Attached {
        let device: MTDevice
        let info: TrackpadInfo
        let registryID: UInt64
        /// The framework's device array owns the devices; it must outlive the registration.
        let list: CFArray
    }

    /// Why the trackpad is not being read when that is not just "none found" (the record layout changed).
    var problem: String? { problemText.withLock { $0 } }

    func start(
        onFrame: @escaping @Sendable (Frame, TrackpadInfo) -> Void,
        onChange: @escaping @MainActor @Sendable (TrackpadInfo?) -> Void
    ) {
        control.async { [self] in
            self.onFrame = onFrame
            self.onChange = onChange
            lastPublished = nil
            halted = false
            problemText.withLock { $0 = nil }
            implausibleRun.store(0, ordering: .relaxed)
            if let attached { sink.withLock { $0 = Sink(onFrame: onFrame, info: attached.info) } }
            if !running {
                running = true
                beginWatching()
            }
            refresh(force: false)
        }
    }

    /// Called on the main actor if the record layout stops making sense (a macOS update changed it).
    func observeProblems(_ handler: @escaping @MainActor @Sendable (String) -> Void) {
        control.async { [self] in onProblem = handler }
    }

    func stop() {
        control.sync { [self] in
            running = false
            pendingRefresh?.cancel()
            pendingRefresh = nil
            detach()
            endWatching()
            retryTimer?.cancel()
            retryTimer = nil
            onFrame = nil
            onChange = nil
            lastPublished = nil
        }
    }

    // MARK: Watching

    private func beginWatching() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, control)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let callbacks: [(String, IOServiceMatchingCallback)] = [
            ("IOServiceFirstMatch", deviceCallback), ("IOServiceTerminate", deviceCallback),
        ]
        for (notification, callback) in callbacks {
            var iterator: io_iterator_t = 0
            let status = IOServiceAddMatchingNotification(
                port, notification, IOServiceMatching("AppleMultitouchDevice"), callback, refcon, &iterator)
            guard status == KERN_SUCCESS else { continue }
            iterators.append(iterator)
            // Drain once to arm it. Pads that exist already are found by the first refresh.
            while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
        }
        // Wake, unlock and a session switch leave the callbacks dead or the pad re-created, and the framework says
        // nothing. Each handler only schedules work on `control`, so the posting (main) thread never waits.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
        ] {
            observe(workspace, name)
        }
        observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsUnlocked"))
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name) {
        let token = center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
            // The pad needs a moment after wake before the framework lists it with working callbacks.
            guard let self else { return }
            control.async { self.schedule(force: true, after: 1.0) }
        }
        observers.append((center, token))
    }

    private func endWatching() {
        for observer in observers { observer.center.removeObserver(observer.token) }
        observers = []
        for iterator in iterators { IOObjectRelease(iterator) }
        iterators = []
        if let port {
            IONotificationPortDestroy(port)
            self.port = nil
        }
    }

    fileprivate func devicesChanged() {
        // Debounced: a re-created pad announces itself in several steps. A removal checks the registry entry, so the
        // pad that vanished and came back is re-registered while a virtual mirror coming and going is ignored.
        schedule(force: false, after: 0.4)
    }

    private func schedule(force: Bool, after delay: TimeInterval) {
        guard running else { return }
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh(force: force) }
        pendingRefresh = work
        control.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// While no pad is attached, look again every few seconds: a pad whose arrival was missed still gets found.
    private func updateRetry() {
        let needed = running && !halted && attached == nil
        if needed, retryTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: control)
            timer.schedule(deadline: .now() + 3, repeating: 3)
            timer.setEventHandler { [weak self] in self?.refresh(force: false) }
            timer.resume()
            retryTimer = timer
        } else if !needed, let timer = retryTimer {
            timer.cancel()
            retryTimer = nil
        }
    }

    // MARK: Attaching

    /// Looks at what is there and attaches to the right pad. With `force` the registration is made again even when
    /// the same pad is still in place.
    private func refresh(force: Bool) {
        guard running, !halted else { return }
        let framework = Multitouch.shared
        guard framework.inputAvailable else {
            reportProblem("The multitouch framework is not available on this macOS.")
            return
        }
        let records = TrackpadRecord.all()
        guard let list = framework.createList?()?.takeRetainedValue(),
            let pick = TrackpadCatalog.devices(in: list, records: records).first
        else {
            if attached != nil { inputLog.notice("trackpad gone") }
            detach()
            publish(nil)
            updateRetry()
            return
        }
        if !force, let attached, attached.info.multitouchID == pick.record.multitouchID,
            attached.registryID == pick.record.registryID
        {
            updateRetry()
            return
        }
        attach(pick, list: list)
        updateRetry()
    }

    private func attach(_ pick: TrackpadDevice, list: CFArray) {
        detach()
        let framework = Multitouch.shared
        let info = TrackpadInfo(
            name: pick.record.displayName, surface: pick.record.surface, multitouchID: pick.record.multitouchID,
            isBuiltIn: pick.record.isBuiltIn)
        guard let onFrame else { return }
        sink.withLock { $0 = Sink(onFrame: onFrame, info: info) }
        implausibleRun.store(0, ordering: .relaxed)
        frameRoute.withLock {
            $0 = FrameRoute(key: UInt(bitPattern: pick.device)) { [weak self] base, count, timestamp in
                self?.receive(base, count: count, timestamp: timestamp)
            }
        }
        framework.register?(pick.device, touchFrameCallback)
        _ = framework.start?(pick.device, 0)
        attached = Attached(device: pick.device, info: info, registryID: pick.record.registryID, list: list)
        inputLog.notice("reading \(info.name, privacy: .public) \(info.surface.widthMillimetres, privacy: .public) x \(info.surface.heightMillimetres, privacy: .public) mm")
        publish(info)
    }

    private func detach() {
        frameRoute.withLock { $0 = nil }
        sink.withLock { $0 = nil }
        guard let current = attached else { return }
        attached = nil
        let framework = Multitouch.shared
        framework.unregister?(current.device, touchFrameCallback)
        _ = framework.stop?(current.device)
        withExtendedLifetime(current.list) {}
    }

    private func publish(_ info: TrackpadInfo?) {
        if let last = lastPublished, last == info { return }
        lastPublished = .some(info)
        guard let handler = onChange else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { handler(info) } }
    }

    private func reportProblem(_ text: String) {
        inputLog.error("\(text, privacy: .public)")
        problemText.withLock { $0 = text }
        halted = true
        detach()
        publish(nil)
        updateRetry()
        guard let handler = onProblem else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { handler(text) } }
    }

    // MARK: Frames

    /// The framework's callback thread. Decodes the records (their memory is valid only during the callback), checks
    /// them and hands the frame to the frame queue; the button state and key clock are read there, not here.
    private func receive(_ base: UnsafeRawPointer?, count: Int, timestamp: Double) {
        var records: [TouchRecord] = []
        var plausible = (0...32).contains(count)
        if plausible, let base {
            records.reserveCapacity(count)
            for index in 0..<count {
                let record = TouchRecord(base, index: index)
                if !record.isPlausible { plausible = false }
                records.append(record)
            }
        } else if count > 0 {
            plausible = false
        }
        guard plausible else {
            // Garbage is never passed on. Several in a row mean the layout changed.
            if implausibleRun.add(1, ordering: .relaxed).newValue >= Self.implausibleLimit,
                implausibleRun.compareExchange(
                    expected: Self.implausibleLimit, desired: Self.implausibleLimit + 1_000_000,
                    ordering: .relaxed).exchanged
            {
                control.async { [self] in
                    reportProblem(
                        "The trackpad's touch records no longer look as expected: macOS may have changed their layout.")
                }
            }
            return
        }
        implausibleRun.store(0, ordering: .relaxed)
        let decoded = records
        frameQueue.async { [self] in
            guard let sink = sink.withLock({ $0 }) else { return }
            let frame = Frame(
                time: timestamp * 1000, contacts: decoded.compactMap(\.contact),
                buttonDown: CGEventSource.buttonState(.hidSystemState, button: .left),
                sinceKeyPress: CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) * 1000)
            sink.onFrame(frame, sink.info)
        }
    }
}
