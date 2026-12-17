import AppKit
import CoreGraphics
import IOKit.ps
import EdgewiseCore
import Metal
import MetalKit
import os

/// Brightness past the system's limit on the built-in XDR panel. A 1×1 pixel window drawing extended dynamic range
/// content tells macOS to open the panel's HDR headroom; the display's gamma table is then scaled up so ordinary
/// content uses it. macOS stays in charge of the panel: the gamma table returns to normal when the boost is dropped,
/// when Edgewise quits or crashes. The boost ends on its own when the screens sleep or lock, when the Mac runs hot, and
/// on battery below `minimumBattery` percent.
///
/// All gamma work (reading, writing, the glide at 125 Hz) runs on this class's own queue; the main thread is only
/// asked for what needs it (the one-pixel window, and the screen's headroom a few times a second while boosting).
final class BoostOutput: @unchecked Sendable {
    static let peakNits = 1600.0
    private static let log = Logger(subsystem: "com.tavsan.edgewise", category: "boost")

    /// Why a boost ended or did not start.
    enum Ending: Sendable, Equatable {
        /// The boost stopped on its own (heat, battery, sleep, lock, another app wrote the table, the panel went).
        case dropped
        /// The panel will not take it: `otherApp` means another app boosts it, so no more snaps until the displays
        /// change; otherwise try again after `pause` seconds. `note` is for the HUD.
        case refused(otherApp: Bool, pause: Double, note: String?)
    }

    private let queue = DispatchQueue(label: "edgewise.boost", qos: .userInteractive)
    private let lock = NSLock()
    private let display: DisplayBrightness
    /// The boost the finger's side holds now. Asked on the boost queue, so a boost dropped in between never comes back.
    private var source: (@Sendable () -> Double?)?
    private var pokePending = false
    private var observers: [NSObjectProtocol] = []

    private var ended: (@Sendable (Ending) -> Void)?
    private var based: (@Sendable (Double) -> Void)?
    private var battery = 20
    /// What readers on other threads may see.
    private var shared = Shared()
    private struct Shared {
        var active = false
        var baseNits: Double?
        var headroom = 1.0
    }

    // State below is touched only on `queue`.
    private var fraction: Double?
    private var displayID: CGDirectDisplayID?
    private var overlay: Overlay?
    private var baseline: Table?
    /// The table as read back right after the boost's last write: what "still ours" is checked against, whatever
    /// the display does with values above 1.
    private var written: Table?
    private var baseNits: Double?
    private var headroom = 1.0
    private var factor: Float = 1
    private var targetFactor: Float = 1
    private var glide: DispatchSourceTimer?
    private var lastGlide: UInt64 = 0
    private var poll: DispatchSourceTimer?
    private var ticks = 0

    init(display: DisplayBrightness) {
        self.display = display
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(
            workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: nil) {
                [weak self] _ in
                guard let self else { return }
                queue.async { self.end(because: "screens slept") }
            })
        observers.append(
            DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: nil
            ) { [weak self] _ in
                guard let self else { return }
                queue.async { self.end(because: "screen locked") }
            })
    }

    /// Where the boost the finger's side holds is read from.
    var wanted: (@Sendable () -> Double?)? {
        get { lock.withLock { source } }
        set { lock.withLock { source = newValue } }
    }

    /// Called (on any thread) when the boost ended on its own or was refused.
    var onEnded: (@Sendable (Ending) -> Void)? {
        get { lock.withLock { ended } }
        set { lock.withLock { ended = newValue } }
    }

    /// Called with the luminance of white measured as the boost turned on, which is the top of the normal range.
    var onBase: (@Sendable (Double) -> Void)? {
        get { lock.withLock { based } }
        set { lock.withLock { based = newValue } }
    }

    /// On battery below this percentage the boost turns off and will not snap in; 0 turns the rule off.
    var minimumBattery: Int {
        get { lock.withLock { battery } }
        set { lock.withLock { battery = newValue } }
    }

    /// The panel has HDR headroom to boost into.
    var isAvailable: Bool { display.snapshot().boostPossible }

    /// The boost position the finger's side holds changed (or may have): bring the panel in line. Returns at once.
    func poke() {
        let schedule = lock.withLock { () -> Bool in
            defer { pokePending = true }
            return !pokePending
        }
        guard schedule else { return }
        queue.async { [self] in
            lock.withLock { pokePending = false }
            follow()
        }
    }

    /// The luminance of white at boost position `fraction`, on the perceptual boost scale: from white without the
    /// boost (0) to the panel's peak (1). Worked out from the position alone, so the HUD never waits for the panel.
    func nits(at fraction: Double) -> Double? {
        guard let white = lock.withLock({ shared.baseNits }) ?? display.snapshot().whiteNits else { return nil }
        return BoostScale.nits(at: fraction, base: white, peak: Self.peakNits)
    }

    /// The most the panel can show right now, in nits, when macOS has opened less headroom than the peak needs (heat,
    /// ambient light). nil while the boost is off, before the headroom opens, or when the peak is in reach.
    var ceiling: Double? {
        let state = lock.withLock { shared }
        guard state.active, let white = state.baseNits, state.headroom > 1.05 else { return nil }
        let reach = white * state.headroom
        return reach < Self.peakNits - 10 ? reach : nil
    }

    // MARK: Following the finger (on `queue`)

    private func follow() {
        guard let wanted = lock.withLock({ source })?() else {
            disengage()
            return
        }
        if fraction == nil, let refusal = engage() {
            let handler = lock.withLock { ended }
            handler?(refusal)
            return
        }
        fraction = min(max(wanted, 0), 1)
        apply()
    }

    private func end(because reason: String) {
        guard fraction != nil else { return }
        Self.log.info("boost dropped: \(reason, privacy: .public)")
        disengage()
        let handler = lock.withLock { ended }
        handler?(.dropped)
    }

    // MARK: Engage and drop

    /// Returns why the boost cannot turn on, or nil once it is on.
    private func engage() -> Ending? {
        guard let id = DisplayBrightness.builtInDisplay() else { return .refused(otherApp: false, pause: 30, note: nil) }
        guard ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else {
            return .refused(otherApp: false, pause: 30, note: "Too warm")
        }
        let minimum = lock.withLock { battery }
        if Self.batteryBelow(minimum) {
            Self.log.info("boost: battery below \(minimum) %; not turning on")
            return .refused(otherApp: false, pause: 30, note: "Battery low")
        }
        guard let table = Self.capture(id) else {
            Self.log.error("boost: no gamma table")
            return .refused(otherApp: false, pause: 30, note: nil)
        }
        // A table already above 1 means another app (BetterDisplay's XDR mode, for one) is boosting: two writers
        // would fight over it.
        if table.red.max() ?? 1 > 1.05 || table.green.max() ?? 1 > 1.05 || table.blue.max() ?? 1 > 1.05 {
            Self.log.info("boost: another app is boosting this display; leaving it alone")
            return .refused(otherApp: true, pause: 0, note: "In use")
        }
        // White is measured before the window opens the headroom, which raises the backlight.
        let opened = DispatchQueue.main.sync { () -> (white: Double?, headroom: Double, overlay: Overlay)? in
            MainActor.assumeIsolated {
                let screen = ScreenSample.current()
                guard screen.display != nil, let overlay = Overlay.open() else { return nil }
                return (DisplayBrightness.liveNits().map { $0.current / max(screen.headroom, 1) }, screen.headroom, overlay)
            }
        }
        guard let opened else { return .refused(otherApp: false, pause: 30, note: nil) }
        baseline = table
        written = table
        displayID = id
        baseNits = opened.white
        headroom = opened.headroom
        overlay = opened.overlay
        lock.withLock {
            shared = Shared(active: true, baseNits: opened.white, headroom: opened.headroom)
        }
        if let white = opened.white { lock.withLock { based }?(white) }
        ticks = 0
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.25, repeating: 0.25, leeway: .milliseconds(25))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        poll = timer
        Self.log.info("boost on from \(opened.white ?? 0, format: .fixed(precision: 0)) nits")
        return nil
    }

    private func disengage() {
        guard fraction != nil || overlay != nil else { return }
        poll?.cancel()
        poll = nil
        stopGlide()
        // Put the table back only if it still holds what the boost wrote. Another app that has written over it since
        // (lid_dimmer blacking out a closed lid, BetterDisplay, ColorSync) owns it now and keeps its table.
        if let displayID, let baseline {
            if tableIsOurs() {
                Self.write(displayID, baseline, factor: 1)
            } else {
                Self.log.info("boost: the gamma table was changed by someone else; leaving it as it is")
            }
        }
        if let overlay {
            DispatchQueue.main.async { MainActor.assumeIsolated { overlay.close() } }
        }
        overlay = nil
        baseline = nil
        written = nil
        displayID = nil
        baseNits = nil
        fraction = nil
        factor = 1
        targetFactor = 1
        lock.withLock { shared = Shared() }
        Self.log.info("boost off")
    }

    // MARK: Gamma

    /// Scales the table towards the panel's peak once the headroom is open. Until macOS opens it, the factor stays 1
    /// so ordinary content does not clip.
    private func apply() {
        guard let fraction else { return }
        var target: Float = 1
        if headroom > 1.05 {
            // The perceptual scale: each share of the boost multiplies white by the same factor, up to the headroom.
            let white = max(baseNits ?? 500, 100)
            let aim = Float(BoostScale.nits(at: fraction, base: white, peak: Self.peakNits) / white)
            target = max(min(Float(headroom), aim), 1)
        }
        targetFactor = target
        guard abs(target - factor) > 0.002, glide == nil else { return }
        // The panel eases to the new level instead of jumping, about 0.15 s to settle.
        lastGlide = DispatchTime.now().uptimeNanoseconds
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.008, repeating: 0.008, leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in self?.glideStep() }
        timer.resume()
        glide = timer
    }

    private func glideStep() {
        guard fraction != nil, let displayID, let baseline else { return stopGlide() }
        // Someone else wrote the table mid-glide: stop writing; the next tick steps the boost aside.
        guard tableIsOurs() else { return stopGlide() }
        let now = DispatchTime.now().uptimeNanoseconds
        let dt = Float(Double(now &- lastGlide) / 1e9)
        lastGlide = now
        let gap = targetFactor - factor
        if abs(gap) < 0.002 {
            factor = targetFactor
        } else {
            factor += gap * (1 - exp(-dt / 0.05))
        }
        written = Self.write(displayID, baseline, factor: factor)
        if factor == targetFactor { stopGlide() }
    }

    private func stopGlide() {
        glide?.cancel()
        glide = nil
    }

    private func tick() {
        guard fraction != nil else { return }
        // Heat or a missing panel ends the boost; macOS would dim the panel on its own when hot.
        if ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
            || DisplayBrightness.builtInDisplay() == nil
        {
            end(because: "thermal state or panel gone")
            return
        }
        // Another app wrote the table: two writers would fight over it, so the boost steps aside.
        if glide == nil, !tableIsOurs() {
            end(because: "another app changed the gamma table")
            return
        }
        ticks += 1
        let minimum = lock.withLock { battery }
        if ticks % 20 == 0, Self.batteryBelow(minimum) {
            end(because: "battery below \(minimum) %")
            return
        }
        // The headroom opens and closes on its own; the main thread reads it, this queue uses it.
        ScreenSample.take { [weak self] sample in
            guard let self else { return }
            queue.async {
                guard self.fraction != nil else { return }
                self.headroom = sample.headroom
                self.lock.withLock { self.shared.headroom = sample.headroom }
                self.apply()
            }
        }
    }

    /// The display's table still holds what the boost last wrote, entry by entry on all three channels.
    private func tableIsOurs() -> Bool {
        guard let displayID, let written, let now = Self.capture(displayID), now.red.count == written.red.count else {
            return false
        }
        func same(_ a: [CGGammaValue], _ b: [CGGammaValue]) -> Bool {
            zip(a, b).allSatisfy { abs($0 - $1) <= max(0.01 * abs($1), 0.002) }
        }
        return same(now.red, written.red) && same(now.green, written.green) && same(now.blue, written.blue)
    }

    /// Running on battery with less than `percent` left.
    static func batteryBelow(_ percent: Int) -> Bool {
        guard percent > 0, let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?,
            type == kIOPSBatteryPowerValue,
            let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return false }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                let current = description[kIOPSCurrentCapacityKey] as? Int,
                let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0
            else { continue }
            return current * 100 / maximum < percent
        }
        return false
    }

    typealias Table = (red: [CGGammaValue], green: [CGGammaValue], blue: [CGGammaValue])

    private static func capture(_ display: CGDirectDisplayID) -> Table? {
        let capacity: UInt32 = 256
        var red = [CGGammaValue](repeating: 0, count: Int(capacity))
        var green = red
        var blue = red
        var count: UInt32 = 0
        guard CGGetDisplayTransferByTable(display, capacity, &red, &green, &blue, &count) == .success, count > 1
        else { return nil }
        return (Array(red.prefix(Int(count))), Array(green.prefix(Int(count))), Array(blue.prefix(Int(count))))
    }

    /// Writes the table scaled by `factor` and returns it as the display reads it back.
    @discardableResult
    private static func write(_ display: CGDirectDisplayID, _ table: Table, factor: Float) -> Table? {
        let red = table.red.map { $0 * factor }
        let green = table.green.map { $0 * factor }
        let blue = table.blue.map { $0 * factor }
        CGSetDisplayTransferByTable(display, UInt32(red.count), red, green, blue)
        return capture(display)
    }
}

/// The one-pixel window that keeps the headroom open. Made and closed on the main thread only.
private final class Overlay: @unchecked Sendable {
    private let window: NSWindow

    private init(window: NSWindow) { self.window = window }

    @MainActor static func open() -> Overlay? {
        guard let screen = NSScreen.screens.first(where: { $0.displayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false })
        else { return nil }
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 1, height: 1), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.canHide = false
        window.animationBehavior = .none
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.contentView = EDRView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        // The top left pixel sits under the panel's rounded corner.
        window.setFrameOrigin(CGPoint(x: screen.frame.minX, y: screen.frame.maxY - 1))
        window.orderFrontRegardless()
        return Overlay(window: window)
    }

    @MainActor func close() {
        window.orderOut(nil)
        window.close()
    }
}

/// One pixel of extended-range white, drawn a few times a second: enough for macOS to keep the headroom open.
private final class EDRView: MTKView, MTKViewDelegate {
    private var queue: MTLCommandQueue?

    init(frame: CGRect) {
        super.init(frame: frame, device: MTLCreateSystemDefaultDevice())
        queue = device?.makeCommandQueue()
        delegate = self
        autoResizeDrawable = false
        drawableSize = CGSize(width: 1, height: 1)
        colorPixelFormat = .rgba16Float
        colorspace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        clearColor = MTLClearColorMake(1, 1, 1, 1)
        preferredFramesPerSecond = 5
        if let layer = layer as? CAMetalLayer {
            layer.wantsExtendedDynamicRangeContent = true
            layer.isOpaque = false
        }
    }

    required init(coder: NSCoder) { fatalError("not used") }

    func draw(in view: MTKView) {
        guard let queue, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
            let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass)
        else { return }
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
}
