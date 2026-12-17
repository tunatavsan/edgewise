import CoreAudio
import Foundation

/// What the default output device is, as last seen.
struct AudioSnapshot: Sendable, Equatable {
    var device: AudioObjectID
    var name: String
    /// The volume scalar (what the output returns to when unmuted).
    var volume: Double
    var muted: Bool
    /// The volume can be written (a few outputs, HDMI for one, have no software volume).
    var settable: Bool
    /// The output has a mute switch Edgewise can write.
    var canMute: Bool
    /// A headset (Bluetooth or the jack), so the headphone limit applies.
    var headphones: Bool
    /// The Mac's own speakers: the HUD does not name them.
    var builtIn: Bool
}

/// The default output device through CoreAudio. Everything a caller asks for comes from a cache that property
/// listeners keep fresh (the default device, its volume, its mute), so asking never waits on the audio system. Writes
/// go through `OutputWriter`, off the caller's thread.
final class AudioOutput: @unchecked Sendable {
    /// kAudioHardwareServiceDeviceProperty_VirtualMainVolume ('vmvc'): one continuous level for every channel.
    private static let virtualMain: AudioObjectPropertySelector = 0x766d_7663
    private static let headphoneSource: UInt32 = 0x6864_706E  // 'hdpn'

    private let queue = DispatchQueue(label: "edgewise.audio", qos: .userInitiated)
    private let lock = NSLock()
    private var cached: AudioSnapshot?
    /// The device whose volume and mute listeners are installed; touched only on `queue`.
    private var watched: AudioObjectID = 0
    /// When Edgewise last wrote a value into the cache ahead of the device; the device's echo of it is not news.
    private var lastNote: UInt64 = 0
    private var listener: AudioObjectPropertyListenerBlock?

    /// Called on the audio queue after the cache changed (a device switch, a volume change from outside).
    var onChange: (@Sendable () -> Void)? {
        get { lock.withLock { change } }
        set { lock.withLock { change = newValue } }
    }
    private var change: (@Sendable () -> Void)?

    init() {
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
        self.listener = listener
        queue.sync {
            var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice, .global)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener)
            refresh()
        }
    }

    /// The latest known state; nil when there is no output device. Never blocks on the audio system.
    func snapshot() -> AudioSnapshot? { lock.withLock { cached } }

    /// Reads the device again in the background; `completion` (if any) runs on the audio queue afterwards.
    func refreshInBackground(then completion: (@Sendable () -> Void)? = nil) {
        queue.async { [self] in
            refresh()
            completion?()
        }
    }

    /// Reads the device now; for the command-line probe, which has no listeners running yet to wait for.
    func refreshNow() { queue.sync { refresh() } }

    // MARK: Cache

    /// Records a value Edgewise is about to write, so the next key press or slide steps from it without waiting for the
    /// device to report it.
    func note(volume: Double?, muted: Bool?) {
        lock.withLock {
            guard var snapshot = cached else { return }
            if let volume { snapshot.volume = volume }
            if let muted { snapshot.muted = muted }
            cached = snapshot
            lastNote = DispatchTime.now().uptimeNanoseconds
        }
        scheduleSettle()
    }

    /// Checks the cache against the device once the echo of our writes has passed; one check covers a run of writes.
    private func scheduleSettle() {
        let schedule = lock.withLock { () -> Bool in
            defer { settling = true }
            return !settling
        }
        guard schedule else { return }
        queue.asyncAfter(deadline: .now() + 0.4) { [self] in
            let recent = lock.withLock { () -> Bool in
                settling = false
                return DispatchTime.now().uptimeNanoseconds &- lastNote < 300_000_000
            }
            if recent { scheduleSettle() } else { refresh() }
        }
    }

    private var settling = false

    private func refresh() {
        guard let device = Self.defaultDevice() else {
            lock.withLock { cached = nil }
            watch(0)
            notify()
            return
        }
        watch(device)
        var next = AudioSnapshot(
            device: device, name: Self.name(of: device), volume: Self.volume(of: device) ?? 0,
            muted: Self.muted(device), settable: Self.isSettable(device), canMute: Self.canMute(device),
            headphones: Self.isHeadphones(device), builtIn: Self.isBuiltIn(device))
        let changed = lock.withLock { () -> Bool in
            // Within a moment of one of our own writes the device may still report the value from before it.
            if let old = cached, old.device == device, DispatchTime.now().uptimeNanoseconds &- lastNote < 300_000_000 {
                next.volume = old.volume
                next.muted = old.muted
            }
            guard next != cached else { return false }
            cached = next
            return true
        }
        if changed { notify() }
    }

    private func notify() { onChange?() }

    private func watch(_ device: AudioObjectID) {
        guard device != watched, let listener else { return }
        if watched != 0 { for var address in Self.watchedAddresses { AudioObjectRemovePropertyListenerBlock(watched, &address, queue, listener) } }
        watched = device
        if device != 0 { for var address in Self.watchedAddresses { AudioObjectAddPropertyListenerBlock(device, &address, queue, listener) } }
    }

    // MARK: Properties

    private enum Scope { case global, output }

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: Scope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope == .global ? kAudioObjectPropertyScopeGlobal : kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
    }

    private static var watchedAddresses: [AudioObjectPropertyAddress] {
        [
            address(virtualMain, .output), address(kAudioDevicePropertyMute, .output),
            address(kAudioDevicePropertyDataSource, .output),
        ]
    }

    private static func defaultDevice() -> AudioObjectID? {
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = address(kAudioHardwarePropertyDefaultOutputDevice, .global)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != 0 ? device : nil
    }

    private static func name(of device: AudioObjectID) -> String {
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = address(kAudioObjectPropertyName, .global)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr, let name else { return "?" }
        return name.takeRetainedValue() as String
    }

    private static func volume(of device: AudioObjectID) -> Double? {
        var address = address(virtualMain, .output)
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return Double(value)
    }

    private static func isSettable(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool {
        var address = address(selector, .output)
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
    }

    private static func isSettable(_ device: AudioObjectID) -> Bool { isSettable(device, virtualMain) }
    private static func canMute(_ device: AudioObjectID) -> Bool { isSettable(device, kAudioDevicePropertyMute) }

    private static func muted(_ device: AudioObjectID) -> Bool {
        var address = address(kAudioDevicePropertyMute, .output)
        guard AudioObjectHasProperty(device, &address) else { return false }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    private static func transport(_ device: AudioObjectID) -> UInt32? {
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = address(kAudioDevicePropertyTransportType, .global)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport) == noErr ? transport : nil
    }

    private static func isBuiltIn(_ device: AudioObjectID) -> Bool { transport(device) == kAudioDeviceTransportTypeBuiltIn }

    /// Headphones, by the output's transport: Bluetooth, or the built-in jack ('hdpn' data source). USB is left out:
    /// it is as often a speaker or an interface as a headset.
    private static func isHeadphones(_ device: AudioObjectID) -> Bool {
        if let kind = transport(device), kind == kAudioDeviceTransportTypeBluetooth || kind == kAudioDeviceTransportTypeBluetoothLE {
            return true
        }
        var source: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = address(kAudioDevicePropertyDataSource, .output)
        guard AudioObjectHasProperty(device, &address),
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, &source) == noErr
        else { return false }
        return source == headphoneSource
    }

    // MARK: Writes (called from the writer's queue)

    @discardableResult
    static func setVolume(_ device: AudioObjectID, _ value: Double) -> Bool {
        var address = address(virtualMain, .output)
        var level = Float32(min(max(value, 0), 1))
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &level) == noErr
    }

    static func setMuted(_ device: AudioObjectID, _ muted: Bool) {
        var address = address(kAudioDevicePropertyMute, .output)
        guard AudioObjectHasProperty(device, &address) else { return }
        var value: UInt32 = muted ? 1 : 0
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }
}
