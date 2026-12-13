import AppKit
import CoreGraphics
import IOKit.ps
import KenarCore
import Metal
import MetalKit
import os

/// Brightness past the system's limit on the built-in XDR panel. A 1×1 pixel window drawing extended dynamic range
/// content tells macOS to open the panel's HDR headroom; the display's gamma table is then scaled up so ordinary
/// content uses it. macOS stays in charge of the panel: the gamma table returns to normal when the boost is dropped,
/// when Kenar quits or crashes. The boost ends on its own when the screens sleep or lock, when the Mac runs hot, and
/// on battery below `minimumBattery` percent.
@MainActor final class Boost {
    static let shared = Boost()
    static let peakNits = 1600.0
    private static let log = Logger(subsystem: "com.tavsan.kenar", category: "boost")

    /// 0...1 inside the boost range; nil while off.
    private(set) var fraction: Double?
    private var display: CGDirectDisplayID?
    private var window: NSWindow?
    private var baseline: Table?
    /// The table as read back right after the boost's last write: what "still ours" is checked against, whatever
    /// the display does with values above 1.
    private var written: Table?
    private var baseNits: Double?
    /// The gamma factor written now, and the one it glides towards.
    private var factor: Float = 1
    private var targetFactor: Float = 1
    private var glide: Task<Void, Never>?
    /// Identifies the running glide, so a cancelled older one never clears a newer one's handle.
    private var glideToken: UUID?
    private var poll: Task<Void, Never>?
    private var ticks = 0
    /// On battery below this percentage the boost turns off and will not snap in; 0 turns the rule off.
    var minimumBattery = 20
    private var observers: [NSObjectProtocol] = []

    private init() {
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(
            workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) {
                _ in MainActor.assumeIsolated { Boost.shared.end(because: "screens slept") }
            })
        observers.append(
            DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
            ) { _ in MainActor.assumeIsolated { Boost.shared.end(because: "screen locked") } })
    }

    /// Ends a boost the user did not end; the engine lets go too, and the next slide can snap in again.
    private func end(because reason: String) {
        guard fraction != nil else { return }
        Self.log.info("boost dropped: \(reason, privacy: .public)")
        disengage()
        Engine.shared.boostDropped()
    }

    /// The built-in panel has HDR headroom to boost into.
    var isAvailable: Bool { builtInScreen()?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1 > 1.5 }

    /// The luminance of white at boost position `fraction`, on the perceptual boost scale: from white without the
    /// boost (0) to the panel's peak (1). Worked out from the position alone, so the HUD never waits for the panel.
    func nits(at fraction: Double) -> Double? {
        guard let white = baseNits ?? Brightness.whiteNits() else { return nil }
        return BoostScale.nits(at: fraction, base: white, peak: Self.peakNits)
    }

    /// The most the panel can show right now, in nits, when macOS has opened less headroom than the peak needs (heat,
    /// ambient light). nil while the boost is off, before the headroom opens, or when the peak is in reach.
    var ceiling: Double? {
        guard fraction != nil, let white = baseNits, let screen = builtInScreen() else { return nil }
        let headroom = Double(screen.maximumExtendedDynamicRangeColorComponentValue)
        guard headroom > 1.05 else { return nil }
        let reach = white * headroom
        return reach < Self.peakNits - 10 ? reach : nil
    }

    enum Refusal {
        /// Another app is boosting the panel: no point trying again until the displays change.
        case otherApp
        /// Heat, battery, no panel or no table: worth trying again later.
        case notNow
    }

    /// Sets the boost; nil drops it. When the panel will not take it, the engine lets go too.
    func set(_ fraction: Double?) {
        guard let fraction else {
            disengage()
            return
        }
        if self.fraction == nil, let refusal = engage() {
            Engine.shared.boostDropped(
                refused: refusal == .otherApp, pause: refusal == .notNow ? 30 : 0, note: refusalNote)
            return
        }
        self.fraction = min(max(fraction, 0), 1)
        apply()
    }

    // MARK: Engage and drop

    /// Why the last attempt to turn the boost on failed, in a word or two for the HUD; nil when there is nothing the
    /// user can act on.
    private(set) var refusalNote: String?

    /// Returns why the boost cannot turn on, or nil once it is on.
    private func engage() -> Refusal? {
        refusalNote = nil
        guard let screen = builtInScreen(), let id = screen.displayID else { return .notNow }
        guard ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else {
            refusalNote = "Too warm"
            return .notNow
        }
        if Self.batteryBelow(minimumBattery) {
            Self.log.info("boost: battery below \(self.minimumBattery) %; not turning on")
            refusalNote = "Battery low"
            return .notNow
        }
        guard let table = Self.capture(id) else {
            Self.log.error("boost: no gamma table")
            return .notNow
        }
        // A table already above 1 means another app (BetterDisplay's XDR mode, for one) is boosting: two writers
        // would fight over it.
        if table.red.max() ?? 1 > 1.05 || table.green.max() ?? 1 > 1.05 || table.blue.max() ?? 1 > 1.05 {
            Self.log.info("boost: another app is boosting this display; leaving it alone")
            refusalNote = "In use"
            return .otherApp
        }
        baseline = table
        written = table
        display = id
        baseNits = Brightness.whiteNits()
        if let baseNits { Engine.shared.setTopNits(baseNits) }
        ticks = 0
        window = Self.makeOverlay(on: screen)
        poll = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                self?.tick()
            }
        }
        Self.log.info("boost on from \(self.baseNits ?? 0, format: .fixed(precision: 0)) nits")
        return nil
    }

    private func disengage() {
        guard fraction != nil || window != nil else { return }
        poll?.cancel()
        poll = nil
        glide?.cancel()
        glide = nil
        glideToken = nil
        // Put the table back only if it still holds what the boost wrote. Another app that has written over it since
        // (lid_dimmer blacking out a closed lid, BetterDisplay, ColorSync) owns it now and keeps its table.
        if let display, let baseline {
            if tableIsOurs() {
                Self.write(display, baseline, factor: 1)
            } else {
                Self.log.info("boost: the gamma table was changed by someone else; leaving it as it is")
            }
        }
        window?.orderOut(nil)
        window?.close()
        window = nil
        baseline = nil
        written = nil
        display = nil
        baseNits = nil
        fraction = nil
        factor = 1
        targetFactor = 1
        Self.log.info("boost off")
    }

    // MARK: Gamma

    /// Scales the table towards the panel's peak once the headroom is open. Until macOS opens it, the factor stays 1
    /// so ordinary content does not clip.
    private func apply() {
        guard let fraction, let display, let baseline, let screen = builtInScreen() else { return }
        let headroom = Float(screen.maximumExtendedDynamicRangeColorComponentValue)
        var target: Float = 1
        if headroom > 1.05 {
            // The perceptual scale: each share of the boost multiplies white by the same factor, up to the headroom.
            let white = max(baseNits ?? 500, 100)
            let aim = Float(BoostScale.nits(at: fraction, base: white, peak: Self.peakNits) / white)
            target = max(min(headroom, aim), 1)
        }
        targetFactor = target
        guard abs(target - factor) > 0.002, glide == nil else { return }
        // The panel eases to the new level instead of jumping, about 0.15 s to settle.
        let token = UUID()
        glideToken = token
        glide = Task { @MainActor [weak self] in
            var last = ContinuousClock.now
            while !Task.isCancelled, let self, self.fraction != nil {
                try? await Task.sleep(for: .milliseconds(8))
                guard !Task.isCancelled else { break }
                // Someone else wrote the table mid-glide: stop writing; the next tick steps the boost aside.
                guard self.tableIsOurs() else { break }
                let now = ContinuousClock.now
                let dt = Float((now - last) / .seconds(1))
                last = now
                let gap = self.targetFactor - self.factor
                if abs(gap) < 0.002 {
                    self.factor = self.targetFactor
                } else {
                    self.factor += gap * (1 - exp(-dt / 0.05))
                }
                self.written = Self.write(display, baseline, factor: self.factor)
                if self.factor == self.targetFactor { break }
            }
            if let self, self.glideToken == token {
                self.glide = nil
                self.glideToken = nil
            }
        }
    }

    private func tick() {
        guard fraction != nil else { return }
        // Heat or a missing panel ends the boost; macOS would dim the panel on its own when hot.
        if ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
            || builtInScreen() == nil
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
        if ticks % 20 == 0, Self.batteryBelow(minimumBattery) {
            end(because: "battery below \(minimumBattery) %")
            return
        }
        apply()
    }

    /// The display's table still holds what the boost last wrote, entry by entry on all three channels.
    private func tableIsOurs() -> Bool {
        guard let display, let written, let now = Self.capture(display), now.red.count == written.red.count else {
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

    // MARK: The EDR window

    private static func makeOverlay(on screen: NSScreen) -> NSWindow {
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
        return window
    }

    private func builtInScreen() -> NSScreen? {
        NSScreen.screens.first { $0.displayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false }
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

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }
}
