import CoreAudio
import Foundation
import EdgewiseCore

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
    /// What the output is, for the level display's icon.
    var kind: OutputKind
}

/// Where the sound goes, named, as the level display shows it.
struct OutputLabel: Sendable, Equatable {
    var name: String
    var kind: OutputKind

    init(name: String, kind: OutputKind) {
        self.name = name
        self.kind = kind
    }

    init(_ snapshot: AudioSnapshot) { self.init(name: snapshot.name, kind: snapshot.kind) }
}

extension LevelHUD {
    /// Names the output on a volume state (nil clears it, for brightness).
    mutating func setOutput(_ label: OutputLabel?) {
        device = label?.name
        deviceKind = label?.kind
    }
}

/// One sound output as the audio system describes it.
struct OutputDevice: Sendable, Equatable, Identifiable {
    var id: AudioObjectID
    /// Stable across restarts and reconnects; what a choice is remembered by.
    var uid: String
    var name: String
    /// `kAudioDevicePropertyTransportType` ('bltn', 'blue', 'usb ', 'hdmi' …); nil when unreadable.
    var transport: UInt32?
    /// The output's data source ('hdpn' for the jack's headphones); nil when it has none.
    var dataSource: UInt32?
    var modelUID: String?
    var kind: OutputKind
    var hidden: Bool
    var canBeDefault: Bool

    /// Whether a top-edge scrub offers it.
    var listable: Bool { OutputClassifier.isListable(hasOutputStreams: true, hidden: hidden, canBeDefault: canBeDefault) }
}

extension OutputKind {
    init(_ kind: SoundOutputKind) {
        switch kind {
        case .speakers: self = .speakers
        case .airPods: self = .airPods
        case .headphones: self = .headphones
        case .display: self = .display
        case .external: self = .external
        }
    }

    /// An SF Symbol for the kind, for places that list outputs.
    var symbol: String {
        switch self {
        case .speakers: "laptopcomputer"
        case .airPods: "airpods"
        case .headphones: "headphones"
        case .display: "display"
        case .external: "hifispeaker"
        }
    }

    var word: String {
        switch self {
        case .speakers: "speakers"
        case .airPods: "airPods"
        case .headphones: "headphones"
        case .display: "display"
        case .external: "external"
        }
    }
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
    private var devicesListener: AudioObjectPropertyListenerBlock?
    /// The outputs a scrub lists, read when the device list changes; guarded by `lock`.
    private var listed: [OutputDevice] = []

    /// Called on the audio queue after the cache changed (a device switch, a volume change from outside).
    var onChange: (@Sendable () -> Void)? {
        get { lock.withLock { change } }
        set { lock.withLock { change = newValue } }
    }
    private var change: (@Sendable () -> Void)?

    init() {
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
        self.listener = listener
        // The device list changes when headphones connect or a display wakes; the cache keeps a scrub from asking the
        // audio system on the main thread. The block does not touch main-actor state, and `[weak self]` keeps it
        // from outliving this object.
        let devicesListener: AudioObjectPropertyListenerBlock = { @Sendable [weak self] _, _ in self?.refreshDevices() }
        self.devicesListener = devicesListener
        queue.sync {
            var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice, .global)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener)
            var devices = Self.address(kAudioHardwarePropertyDevices, .global)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &devices, queue, devicesListener)
            refreshDevices()
            refresh()
        }
    }

    /// The outputs a scrub steps through, in the system's order; from the cache, never waits on the audio system.
    func outputs() -> [OutputDevice] { lock.withLock { listed } }

    /// Makes the output with this UID the default, then reads the new state and calls `completion` (on the audio queue)
    /// with whether it worked. Returns at once.
    func makeDefault(uid: String, then completion: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            let device = lock.withLock { listed.first { $0.uid == uid } }
            guard let device, Self.setDefault(device.id) else {
                completion(false)
                return
            }
            refresh()
            completion(true)
        }
    }

    private func refreshDevices() {
        let next = Self.allOutputs().filter(\.listable)
        lock.withLock { listed = next }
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
            headphones: Self.isHeadphones(device), kind: Self.describe(device).kind)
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

    private static func dataSource(_ device: AudioObjectID) -> UInt32? {
        var source: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = address(kAudioDevicePropertyDataSource, .output)
        guard AudioObjectHasProperty(device, &address),
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, &source) == noErr
        else { return nil }
        return source
    }

    private static func string(_ selector: AudioObjectPropertySelector, of device: AudioObjectID) -> String? {
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = address(selector, .global)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func flag(_ selector: AudioObjectPropertySelector, of device: AudioObjectID, _ scope: Scope) -> Bool? {
        var address = address(selector, scope)
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value != 0
    }

    /// Whether the device has any output stream.
    private static func hasOutput(_ device: AudioObjectID) -> Bool {
        var address = address(kAudioDevicePropertyStreams, .output)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }

    /// Everything the audio system says about one device.
    static func describe(_ device: AudioObjectID) -> OutputDevice {
        let label = name(of: device)
        let uid = string(kAudioDevicePropertyDeviceUID, of: device) ?? "id:\(device)"
        let modelUID = string(kAudioDevicePropertyModelUID, of: device)
        let transport = transport(device)
        let source = dataSource(device)
        return OutputDevice(
            id: device, uid: uid, name: label, transport: transport, dataSource: source, modelUID: modelUID,
            kind: OutputKind(OutputClassifier.classify(transport: transport, dataSource: source, name: label, modelUID: modelUID)),
            hidden: flag(kAudioDevicePropertyIsHidden, of: device, .global) ?? false,
            canBeDefault: flag(kAudioDevicePropertyDeviceCanBeDefaultDevice, of: device, .output) ?? true)
    }

    /// Every device with an output stream, hidden ones too, in the system's order.
    static func allOutputs() -> [OutputDevice] {
        var address = address(kAudioHardwarePropertyDevices, .global)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter(hasOutput).map(describe)
    }

    /// The default output's ID, for a command-line report.
    static var defaultOutputID: AudioObjectID? { defaultDevice() }

    @discardableResult
    private static func setDefault(_ device: AudioObjectID) -> Bool {
        var address = address(kAudioHardwarePropertyDefaultOutputDevice, .global)
        var value = device
        return AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &value)
            == noErr
    }

    /// The four characters of a code ('bltn'), for a command-line report.
    static func text(_ code: UInt32?) -> String {
        guard let code, code != 0 else { return "-" }
        let bytes = (0..<4).map { UInt8((code >> UInt32(24 - 8 * $0)) & 0xFF) }
        return String(decoding: bytes, as: UTF8.self)
    }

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
