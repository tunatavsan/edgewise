import AppKit
import ApplicationServices
import CoreAudio
import CoreGraphics
import KenarCore
import os

private let keyLog = Logger(subsystem: "com.tavsan.kenar", category: "keys")

/// Handles the keyboard's volume, mute and brightness keys so Kenar's own HUD shows in place of the system's.
///
/// An event tap takes the media key events before the system does; that needs Accessibility access. A key Kenar
/// cannot serve passes through untouched: brightness while the built-in display is off or the pointer is on another
/// display (BetterDisplay and the system handle those), and volume on an output with a fixed level.
@MainActor final class MediaKeys {
    private enum Key: Int {
        case volumeUp = 0
        case volumeDown = 1
        case brightnessUp = 2
        case brightnessDown = 3
        case mute = 7
    }

    private let engine: Engine
    private let onHUD: (HUDUpdate) -> Void
    private var tap: CFMachPort?
    /// The port as the tap thread sees it, for re-enabling there without touching the main actor.
    private let tapBox = PortBox()
    /// Keys whose press Kenar served; their release is served too.
    private var consumed: Set<Int> = []
    private var source: CFRunLoopSource?
    private var thread: TapThread?
    private var trustPoll: Timer?
    private var settings = KeySettings()
    private var minimumBrightness = 0.02
    /// With headphones, volume up stops here once; the next press goes past it. 0 turns it off.
    private var headphoneLimit = 70
    /// When brightness up last met the top of the range with the boost off: a second press soon after snaps in.
    private var lastPressAtTop: ContinuousClock.Instant?

    init(engine: Engine, onHUD: @escaping (HUDUpdate) -> Void) {
        self.engine = engine
        self.onHUD = onHUD
    }

    var isTrusted: Bool { AXIsProcessTrusted() }
    var isActive: Bool { tap != nil }

    func apply(_ settings: KeySettings, minimumBrightness: Double, headphoneLimit: Int) {
        self.headphoneLimit = headphoneLimit
        self.settings = settings
        self.minimumBrightness = minimumBrightness
        if settings.handleMediaKeys { start() } else { stop() }
    }

    /// Asks for Accessibility access once, then installs the tap as soon as it is granted.
    func start() {
        guard tap == nil else { return }
        guard AXIsProcessTrusted() else {
            if trustPoll == nil {
                let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
                trustPoll = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
                    MainActor.assumeIsolated { [weak self] in
                        guard let self, AXIsProcessTrusted() else { return }
                        self.trustPoll?.invalidate()
                        self.trustPoll = nil
                        if self.settings.handleMediaKeys { self.start() }
                    }
                }
            }
            return
        }
        // NX_SYSDEFINED carries the media keys.
        let mask = CGEventMask(1) << 14
        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                callback: mediaKeyCallback, userInfo: Unmanaged.passUnretained(tapBox).toOpaque())
        else {
            keyLog.error("could not create the media key tap")
            return
        }
        guard let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            CFMachPortInvalidate(tap)
            return
        }
        // Its own thread: a busy main thread never holds up the system-defined events (mouse clicks make them too).
        let thread = TapThread(source: source)
        thread.start()
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        self.thread = thread
        tapBox.port = tap
        tapBox.keys = self
        keyLog.notice("media keys handled")
    }

    func stop() {
        trustPoll?.invalidate()
        trustPoll = nil
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        tapBox.port = nil
        tapBox.keys = nil
        CFMachPortInvalidate(tap)
        thread?.stop()
        thread = nil
        self.tap = nil
        source = nil
    }

    /// Returns true when Kenar served the key and the event must not reach the system.
    fileprivate func handle(_ event: CGEvent) -> Bool {
        guard let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else { return false }
        let data = ns.data1
        let code = (data & 0xFFFF_0000) >> 16
        let state = (data & 0xFF00) >> 8
        guard let key = Key(rawValue: code) else { return false }
        let down = state == 0x0A
        // A release follows its press: once the press was served, the release is too, wherever the pointer went.
        if !down { return consumed.remove(code) != nil }
        let fine = ns.modifierFlags.contains(.option) && ns.modifierFlags.contains(.shift)
        let step = Double(settings.stepPercent) / 100 / (fine ? 5 : 1)
        switch key {
        case .volumeUp, .volumeDown, .mute:
            guard let device = Volume.defaultOutput(), Volume.isSettable(device), let level = Volume.get(device)
            else { return false }
            // A mute key on an output without a settable mute switch would do nothing; let the system have it.
            if key == .mute, !Volume.canMute(device) { return false }
            if down {
                consumed.insert(code)
                changeVolume(device, level: level, key: key, step: step)
            }
            return true
        case .brightnessUp, .brightnessDown:
            guard let display = Brightness.builtInDisplay(), Brightness.isSettable(display),
                Self.pointerIsOn(display), let level = Brightness.get(display)
            else { return false }
            if down {
                consumed.insert(code)
                changeBrightness(display, level: level, up: key == .brightnessUp, step: step)
            }
            return true
        }
    }

    private func changeVolume(_ device: AudioObjectID, level: Double, key: Key, step: Double) {
        var muted = Volume.isMuted(device)
        var next = level
        switch key {
        case .mute:
            muted.toggle()
        case .volumeUp:
            // Like the system: the first press after a mute only unmutes when there is a level to return to.
            if muted, level > 0.001 {
                muted = false
            } else {
                next = Self.stepped(level, by: step, up: true)
                muted = false
                // With headphones the limit stops a press that would go past it; at the limit the next press goes on.
                let cap = Double(headphoneLimit) / 100
                if headphoneLimit > 0, headphoneLimit < 100, level < cap - 0.001, next > cap,
                    Volume.isHeadphones(device)
                {
                    next = cap
                }
            }
        default:
            next = Self.stepped(level, by: step, up: false)
            muted = next < 0.001
        }
        // A glide still running from a slide would write over the key's level and mute state.
        engine.smoother.cancel(.volume(device))
        if next != level { Volume.set(device, next) }
        Volume.setMuted(device, muted)
        engine.writer.prime(.volume(device), muted: muted)
        var state = HUDState(action: .volume, level: next, muted: muted)
        let cap = Double(headphoneLimit) / 100
        if headphoneLimit > 0, headphoneLimit < 100, next <= cap + 0.001, Volume.isHeadphones(device) { state.cap = cap }
        onHUD(.show(state))
        onHUD(.hide(immediately: false))
    }

    private func changeBrightness(_ display: CGDirectDisplayID, level reading: Double, up: Bool, step: Double) {
        let target = OutputWriter.Target.brightness(display)
        // A slide on the left edge owns brightness until it ends; the key does nothing meanwhile.
        guard !engine.smoother.isSliding(target) else { return }
        // While boosted the keys move the boost; below its bottom it drops back to the normal range.
        if let (state, boost) = engine.nudgeBoost(by: (up ? 1 : -1) * step * 2) {
            Boost.shared.set(boost)
            onHUD(.show(state.withLiveNits()))
            onHUD(.hide(immediately: false))
            return
        }
        // A held key steps from where the last press is heading, not from a level still gliding there.
        let level = engine.smoother.target(for: target) ?? reading
        // The wall: a second brightness up within 0.4 s of meeting the top snaps the boost in (Lunar's double tap).
        if up, level >= 0.999 {
            let now = ContinuousClock.now
            if let last = lastPressAtTop, now - last < .milliseconds(400), let (state, boost) = engine.snapBoostFromKey() {
                lastPressAtTop = nil
                Boost.shared.set(boost)
                onHUD(.show(state.withLiveNits()))
                onHUD(.hide(immediately: false))
                return
            }
            lastPressAtTop = now
            var state = HUDState(action: .brightness, level: 1)
            state.stretch = BoostDrive.unarmedStretch / 2  // the wall gives a little: press again to go through
            onHUD(.show(state.withLiveNits()))
            onHUD(.hide(immediately: false))
            return
        }
        lastPressAtTop = nil
        let floor = min(minimumBrightness, level)
        let next = max(Self.stepped(level, by: step, up: up), floor)
        // The same glide a slide gets, so held keys ramp smoothly.
        engine.smoother.begin(target, value: reading, floor: min(floor, reading))
        engine.smoother.retarget(target, next)
        engine.smoother.end(target)
        onHUD(.show(HUDState(action: .brightness, level: next).withLiveNits()))
        onHUD(.hide(immediately: false))
    }

    /// The next multiple of `step` in the direction of the press, so levels always land on the lattice.
    static func stepped(_ level: Double, by step: Double, up: Bool) -> Double {
        let index = level / step
        let next = up ? (index + 0.001).rounded(.down) + 1 : (index - 0.001).rounded(.up) - 1
        return min(max(next * step, 0), 1)
    }

    private static func pointerIsOn(_ display: CGDirectDisplayID) -> Bool {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
        let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        return number == nil || number == display
    }
}

/// The tap's port, shared with the tap thread.
private final class PortBox: @unchecked Sendable {
    private let lock = NSLock()
    private nonisolated(unsafe) var _port: CFMachPort?
    nonisolated(unsafe) weak var keys: MediaKeys?
    var port: CFMachPort? {
        get { lock.withLock { _port } }
        set { lock.withLock { _port = newValue } }
    }
}

/// Runs the tap's run loop source on its own thread until stopped.
private final class TapThread: @unchecked Sendable {
    private let source: CFRunLoopSource
    private let lock = NSLock()
    private var runLoop: CFRunLoop?
    private let ready = DispatchSemaphore(value: 0)

    init(source: CFRunLoopSource) { self.source = source }

    func start() {
        let thread = Thread { [self] in
            lock.withLock { runLoop = CFRunLoopGetCurrent() }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "Kenar media keys"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
    }

    func stop() {
        guard let loop = lock.withLock({ runLoop }) else { return }
        CFRunLoopRemoveSource(loop, source, .commonModes)
        CFRunLoopStop(loop)
    }
}

private let mediaKeyCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let box = Unmanaged<PortBox>.fromOpaque(userInfo).takeUnretainedValue()
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let port = box.port { CGEvent.tapEnable(tap: port, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    // Anything but a media key (subtype 8) passes at once, without waiting for the main thread.
    guard let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else { return Unmanaged.passUnretained(event) }
    nonisolated(unsafe) let unsafeEvent = event
    // The main thread never waits on this one, so the hop cannot deadlock.
    let served = DispatchQueue.main.sync {
        MainActor.assumeIsolated { box.keys?.handle(unsafeEvent) ?? false }
    }
    return served ? nil : Unmanaged.passUnretained(event)
}
