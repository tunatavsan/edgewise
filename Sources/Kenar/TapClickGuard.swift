import AppKit
import os

private let guardLog = Logger(subsystem: "com.tavsan.kenar", category: "taps")

/// Takes back the click macOS makes of a bottom-edge tap when tap to click is on, so tapping for music never clicks
/// whatever is under the pointer (a game's fire button, a link). Physical presses always go through. Runs its own
/// thread, so a busy main thread never delays a click.
final class TapClickGuard: @unchecked Sendable {
    static let shared = TapClickGuard()

    private var tap: CFMachPort?
    /// Guard thread only: the mouse-up of a click taken back is taken back too, if it comes this soon.
    private var swallowUpUntil = 0.0
    /// Guard thread only: buttons whose press the calibration shield held back, so their release is held back too.
    private var shieldedButtons: Set<CGEventType.RawValue> = []
    private var started = false
    private var refreshTimer: DispatchSourceTimer?

    func start() {
        guard !started else { return }
        started = true
        let thread = Thread { [self] in run() }
        thread.name = "Kenar tap click guard"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func run() {
        // Without Accessibility there is no tap; it is tried again until the permission comes.
        var told = false
        var created = makeTap()
        while created == nil {
            if !told { guardLog.error("click guard waiting for Accessibility") }
            told = true
            Thread.sleep(forTimeInterval: 2)
            created = makeTap()
        }
        guard let tap = created else { return }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        Engine.shared.setTapToClick(Self.tapToClick())
        // The preference read is IPC to cfprefsd: it runs off the tap thread, so a stuck daemon never stalls a click.
        let refresh = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        refresh.schedule(deadline: .now() + 5, repeating: 5)
        refresh.setEventHandler { Engine.shared.setTapToClick(Self.tapToClick()) }
        refresh.resume()
        refreshTimer = refresh
        guardLog.info("click guard on")
        CFRunLoopRun()
    }

    private func makeTap() -> CFMachPort? {
        guard AXIsProcessTrusted() else { return nil }
        let types: [CGEventType] = [
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
        ]
        let mask = types.reduce(0) { $0 | (1 << $1.rawValue) }
        return CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, info in
                guard let info else { return Unmanaged.passUnretained(event) }
                return Unmanaged<TapClickGuard>.fromOpaque(info).takeUnretainedValue().handle(type, event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
    }

    /// Tap to click, from the built-in trackpad's settings (on when the setting cannot be read, so a tap's click is
    /// still taken back).
    private static func tapToClick() -> Bool {
        let domain = "com.apple.AppleMultitouchTrackpad" as CFString
        CFPreferencesAppSynchronize(domain)
        guard let value = CFPreferencesCopyAppValue("Clicking" as CFString, domain) as? NSNumber else { return true }
        return value.boolValue
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        // During a calibration step a press outside the Kenar window, and its release, go nowhere.
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if CalibrationShield.holds(event.location) {
                shieldedButtons.insert(type.rawValue)
                return nil
            }
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            let down: CGEventType = type == .leftMouseUp ? .leftMouseDown : type == .rightMouseUp ? .rightMouseDown : .otherMouseDown
            if shieldedButtons.remove(down.rawValue) != nil { return nil }
        default:
            break
        }
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .leftMouseDown:
            if Engine.shared.claimTapClick() {
                swallowUpUntil = ProcessInfo.processInfo.systemUptime + 0.6
                guardLog.info(
                    "took back the click of a bottom-edge tap (pressure \(event.getDoubleValueField(.mouseEventPressure), privacy: .public))"
                )
                return nil
            }
        case .leftMouseUp:
            if ProcessInfo.processInfo.systemUptime < swallowUpUntil {
                swallowUpUntil = 0
                return nil
            }
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }
}
