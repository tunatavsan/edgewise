import AppKit
import CoreAudio
import CoreGraphics
import Foundation
import IOKit

// Volume through CoreAudio and built-in display brightness through the private DisplayServices framework.
// Writing values directly does not raise the system OSD; the HUD is Kenar's own.

enum Volume {
    /// kAudioHardwareServiceDeviceProperty_VirtualMainVolume ('vmvc'): one continuous level for every channel.
    private static let virtualMain: AudioObjectPropertySelector = 0x766d_7663

    static func defaultOutput() -> AudioObjectID? {
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != 0 ? device : nil
    }

    static func name(_ device: AudioObjectID) -> String {
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr, let name else { return "?" }
        return name.takeRetainedValue() as String
    }

    private static var levelAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: virtualMain, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    }

    private static var muteAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
    }

    static func isSettable(_ device: AudioObjectID) -> Bool {
        var address = levelAddress
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
    }

    static func get(_ device: AudioObjectID) -> Double? {
        var address = levelAddress
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return Double(value)
    }

    @discardableResult
    static func set(_ device: AudioObjectID, _ value: Double) -> Bool {
        var address = levelAddress
        var level = Float32(min(max(value, 0), 1))
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &level)
            == noErr
    }

    /// Headphones, by the output's transport: Bluetooth, or the built-in jack ('hdpn' data source). USB is left out:
    /// it is as often a speaker or an interface as a headset.
    static func isHeadphones(_ device: AudioObjectID) -> Bool {
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport) == noErr,
            transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
        {
            return true
        }
        var source: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDataSource, mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(device, &address),
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, &source) == noErr
        else { return false }
        return source == 0x6864_706E  // 'hdpn'
    }

    static func isMuted(_ device: AudioObjectID) -> Bool {
        var address = muteAddress
        guard AudioObjectHasProperty(device, &address) else { return false }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    /// Whether the output has a mute switch Kenar can write; without one a mute key must pass to the system.
    static func canMute(_ device: AudioObjectID) -> Bool {
        var address = muteAddress
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
    }

    static func setMuted(_ device: AudioObjectID, _ muted: Bool) {
        var address = muteAddress
        guard AudioObjectHasProperty(device, &address) else { return }
        var value: UInt32 = muted ? 1 : 0
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }
}

enum Brightness {
    private static let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let handle = dlopen(path, RTLD_LAZY), let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }

    private static let getter = symbol(
        "DisplayServicesGetBrightness",
        as: (@convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32).self)
    private static let setter = symbol(
        "DisplayServicesSetBrightness", as: (@convention(c) (CGDirectDisplayID, Float) -> Int32).self)
    private static let canChange = symbol(
        "DisplayServicesCanChangeBrightness", as: (@convention(c) (CGDirectDisplayID) -> Bool).self)

    /// The built-in panel, when it is awake and part of the desktop (not with the lid closed).
    static func builtInDisplay() -> CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return nil }
        return displays.first { CGDisplayIsBuiltin($0) != 0 }
    }

    static func isSettable(_ display: CGDirectDisplayID) -> Bool {
        getter != nil && setter != nil && (canChange?(display) ?? false)
    }

    static func get(_ display: CGDirectDisplayID) -> Double? {
        var value: Float = 0
        guard let getter, getter(display, &value) == 0 else { return nil }
        return Double(value)
    }

    @discardableResult
    static func set(_ display: CGDirectDisplayID, _ value: Double) -> Bool {
        setter?(display, Float(min(max(value, 0), 1))) == 0
    }
}

extension Brightness {
    /// The built-in panel's luminance right now, in nits, and the most the system allows it at the moment (which
    /// follows ambient light). Read from the display framebuffer's `IOMFBBrightnessLevel` and `BLNitsCap`, 16.16
    /// fixed point; the backlight driver's own `BrightnessMilliNits` is a stale snapshot. nil off Apple silicon
    /// laptops or with the lid closed.
    static func liveNits() -> (current: Double, cap: Double?)? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("disp0"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        func value(_ key: String) -> Double? {
            let options = IOOptionBits(kIORegistryIterateRecursively)
            guard let raw = IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, nil, options)
                as? Int, raw > 0
            else { return nil }
            return Double(raw) / 65536
        }
        guard let current = value("IOMFBBrightnessLevel") else { return nil }
        return (current, value("BLNitsCap"))
    }

    /// The luminance of ordinary white on the built-in panel, in nits. The framebuffer level is the backlight, which
    /// macOS raises above white by the EDR headroom whenever HDR content is on screen, so it is divided back out.
    /// Tells the engine where the top of the range is, from white measured now at the panel's actual level (not a
    /// level still gliding), so the detents sit on the nits they name.
    @MainActor static func learnTop(white: Double? = nil) {
        guard let display = builtInDisplay(), let level = get(display), let white = white ?? whiteNits() else { return }
        Engine.shared.observeWhite(nits: white, level: level)
    }

    /// White in nits for the HUD, read at most about 15 times a second (each reading walks the display driver's
    /// registry, about 0.2 ms, and a slide asks up to 125 times a second). The top of the range is learned from it at
    /// most every 2 seconds.
    @MainActor static func recentWhiteNits() -> Double? {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = whiteCache, now - cached.time < 0.066 { return cached.nits }
        let nits = whiteNits()
        whiteCache = nits.map { (nits: $0, time: now) }
        if let nits, now - lastLearned >= 2 {
            lastLearned = now
            learnTop(white: nits)
        }
        return nits
    }

    @MainActor private static var whiteCache: (nits: Double, time: TimeInterval)?
    @MainActor private static var lastLearned: TimeInterval = 0

    @MainActor static func whiteNits() -> Double? {
        guard let backlight = liveNits()?.current else { return nil }
        let headroom = NSScreen.screens.first { $0.displayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false }?
            .maximumExtendedDynamicRangeColorComponentValue ?? 1
        return backlight / max(Double(headroom), 1)
    }
}
