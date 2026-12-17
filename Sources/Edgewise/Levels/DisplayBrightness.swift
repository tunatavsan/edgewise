import AppKit
import CoreGraphics
import Foundation
import IOKit

/// What the screens look like from the main thread, which is the only thread that may ask `NSScreen`.
struct ScreenSample: Sendable, Equatable {
    /// How far above 1 the built-in panel's white can go right now (extended dynamic range headroom).
    var headroom: Double
    /// The most headroom the panel could ever open; above 1.5 it is an XDR panel the boost can use.
    var potentialHeadroom: Double
    /// The built-in screen's display, when it is part of the desktop.
    var display: CGDirectDisplayID?

    static let none = ScreenSample(headroom: 1, potentialHeadroom: 1, display: nil)

    @MainActor static func current() -> ScreenSample {
        guard let screen = NSScreen.screens.first(where: { $0.displayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false })
        else { return .none }
        return ScreenSample(
            headroom: Double(screen.maximumExtendedDynamicRangeColorComponentValue),
            potentialHeadroom: Double(screen.maximumPotentialExtendedDynamicRangeColorComponentValue),
            display: screen.displayID)
    }

    /// Takes a sample from any thread. Blocks on the main thread unless already there: used at start-up and by the
    /// command-line probe only.
    static func takeBlocking() -> ScreenSample {
        if Thread.isMainThread { return MainActor.assumeIsolated { current() } }
        return DispatchQueue.main.sync { MainActor.assumeIsolated { current() } }
    }

    /// Takes a sample on the main thread without making the caller wait.
    static func take(_ deliver: @escaping @Sendable (ScreenSample) -> Void) {
        DispatchQueue.main.async { deliver(MainActor.assumeIsolated { current() }) }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }
}

/// The built-in panel's brightness: DisplayServices (private) for the level, the display driver's registry for the
/// luminance. Callers get a cache that a background refresh keeps fresh, so a slide never starts by waiting on the
/// display driver. The refresh runs every few seconds when idle, about 15 times a second while a slide or a key press
/// needs live nits, after every change of the displays, and on request.
final class DisplayBrightness: @unchecked Sendable {
    struct Snapshot: Sendable, Equatable {
        /// The built-in display, when it is awake and part of the desktop (not with the lid closed).
        var display: CGDirectDisplayID?
        var settable = false
        /// DisplayServices' level, 0...1.
        var level: Double?
        /// The luminance of ordinary white now, in nits.
        var whiteNits: Double?
        var screen = ScreenSample.none

        /// The panel can show brighter than the system's top: an XDR panel.
        var boostPossible: Bool { display != nil && screen.potentialHeadroom > 1.5 }
    }

    private static let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
    private nonisolated(unsafe) static let handle = dlopen(path, RTLD_LAZY)

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let handle, let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }

    private static let getter = symbol(
        "DisplayServicesGetBrightness",
        as: (@convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32).self)
    private static let setter = symbol(
        "DisplayServicesSetBrightness", as: (@convention(c) (CGDirectDisplayID, Float) -> Int32).self)
    private static let canChange = symbol(
        "DisplayServicesCanChangeBrightness", as: (@convention(c) (CGDirectDisplayID) -> Bool).self)

    private let queue = DispatchQueue(label: "edgewise.display", qos: .userInitiated)
    private let lock = NSLock()
    private var cached = Snapshot()
    private var timer: DispatchSourceTimer?
    /// Until this uptime (seconds) the refresh runs fast.
    private var fastUntil = 0.0
    private var fast = false
    private var change: (@Sendable () -> Void)?
    private var reading: (@Sendable (_ level: Double, _ whiteNits: Double) -> Void)?

    /// Called after the displays were reconfigured (a screen came or went, the lid closed).
    var onScreensChanged: (@Sendable () -> Void)? {
        get { lock.withLock { change } }
        set { lock.withLock { change = newValue } }
    }

    /// Called after each refresh with a level and the white measured with it, for learning where the range's top is.
    var onReading: (@Sendable (_ level: Double, _ whiteNits: Double) -> Void)? {
        get { lock.withLock { reading } }
        set { lock.withLock { reading = newValue } }
    }

    init() {
        finish(ScreenSample.takeBlocking())
        CGDisplayRegisterReconfigurationCallback(Self.reconfigured, Unmanaged.passUnretained(self).toOpaque())
        queue.async { [self] in schedule(fast: false) }
    }

    deinit {
        CGDisplayRemoveReconfigurationCallback(Self.reconfigured, Unmanaged.passUnretained(self).toOpaque())
        timer?.cancel()
    }

    private static let reconfigured: CGDisplayReconfigurationCallBack = { _, flags, info in
        guard let info, !flags.contains(.beginConfigurationFlag) else { return }
        Unmanaged<DisplayBrightness>.fromOpaque(info).takeUnretainedValue().displaysChanged()
    }

    func snapshot() -> Snapshot { lock.withLock { cached } }

    /// Records a level Edgewise is writing, so a key press right after steps from it.
    func note(level: Double) { lock.withLock { cached.level = level } }

    /// Reads the panel again in the background; `completion` (if any) runs on the display queue afterwards.
    func refreshInBackground(then completion: (@Sendable () -> Void)? = nil) {
        ScreenSample.take { [self] sample in
            queue.async {
                self.finish(sample)
                completion?()
            }
        }
    }

    /// Reads the panel now with a screen sample the caller took; for the command-line probe.
    func refreshNow(screen: ScreenSample) { queue.sync { finish(screen) } }

    /// Keeps the refresh fast (about 15 times a second) for the next `seconds`: a slide or key press shows live nits.
    func sampleFast(for seconds: Double) {
        queue.async { [self] in
            fastUntil = max(fastUntil, ProcessInfo.processInfo.systemUptime + seconds)
            if !fast { schedule(fast: true) }
        }
    }

    private func displaysChanged() {
        refreshInBackground()
        onScreensChanged?()
    }

    // MARK: Timer (on `queue`)

    private func schedule(fast: Bool) {
        timer?.cancel()
        self.fast = fast
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(
            deadline: .now() + (fast ? 0.066 : 3), repeating: fast ? 0.066 : 3, leeway: fast ? .milliseconds(10) : .seconds(1))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if fast, ProcessInfo.processInfo.systemUptime > fastUntil { schedule(fast: false) }
            refreshInBackground()
        }
        timer.resume()
        self.timer = timer
    }

    // MARK: Reading (on `queue`)

    private func finish(_ screen: ScreenSample) {
        var next = Snapshot(screen: screen)
        if let display = Self.builtInDisplay() {
            next.display = display
            next.settable = Self.isSettable(display)
            next.level = Self.level(display)
            if let backlight = Self.liveNits()?.current {
                next.whiteNits = backlight / max(screen.headroom, 1)
            }
        }
        lock.withLock { cached = next }
        if let level = next.level, let white = next.whiteNits { onReading?(level, white) }
    }

    /// The built-in panel, when it is awake and part of the desktop.
    static func builtInDisplay() -> CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return nil }
        return displays.first { CGDisplayIsBuiltin($0) != 0 }
    }

    private static func isSettable(_ display: CGDirectDisplayID) -> Bool {
        getter != nil && setter != nil && (canChange?(display) ?? false)
    }

    private static func level(_ display: CGDirectDisplayID) -> Double? {
        var value: Float = 0
        guard let getter, getter(display, &value) == 0 else { return nil }
        return Double(value)
    }

    /// Writes the level (from the writer's queue).
    @discardableResult
    static func setLevel(_ display: CGDirectDisplayID, _ value: Double) -> Bool {
        setter?(display, Float(min(max(value, 0), 1))) == 0
    }

    /// The built-in panel's luminance right now, in nits, and the most the system allows it at the moment (which
    /// follows ambient light). Read from the display framebuffer's `IOMFBBrightnessLevel` and `BLNitsCap`, 16.16
    /// fixed point; the backlight driver's own `BrightnessMilliNits` is a stale snapshot. nil off Apple silicon
    /// laptops or with the lid closed. The framebuffer level is the backlight, which macOS raises above white by the
    /// EDR headroom whenever HDR content is on screen, so callers divide the headroom back out.
    static func liveNits() -> (current: Double, cap: Double?)? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("disp0"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        func value(_ key: String) -> Double? {
            let options = IOOptionBits(kIORegistryIterateRecursively)
            guard let raw = IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, nil, options) as? Int,
                raw > 0
            else { return nil }
            return Double(raw) / 65536
        }
        guard let current = value("IOMFBBrightnessLevel") else { return nil }
        return (current, value("BLNitsCap"))
    }
}
