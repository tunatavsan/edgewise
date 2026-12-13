import CoreFoundation
import Foundation
import IOKit

// Bindings to the private MultitouchSupport framework, resolved at run time so nothing links against it.
// The touch record layout is undocumented; RawTouch reads the 96-byte layout verified on macOS 27.

typealias MTDevice = UnsafeMutableRawPointer
typealias MTFrameCallback = @convention(c) (MTDevice?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32

enum Multitouch {
    private static let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let handle = dlopen(path, RTLD_LAZY), let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }

    static let createList = symbol("MTDeviceCreateList", as: (@convention(c) () -> Unmanaged<CFArray>?).self)
    static let register = symbol(
        "MTRegisterContactFrameCallback", as: (@convention(c) (MTDevice, MTFrameCallback) -> Void).self)
    static let unregister = symbol(
        "MTUnregisterContactFrameCallback", as: (@convention(c) (MTDevice, MTFrameCallback) -> Void).self)
    static let start = symbol("MTDeviceStart", as: (@convention(c) (MTDevice, Int32) -> Int32).self)
    static let stop = symbol("MTDeviceStop", as: (@convention(c) (MTDevice) -> Int32).self)
    static let familyID = symbol(
        "MTDeviceGetFamilyID", as: (@convention(c) (MTDevice, UnsafeMutablePointer<Int32>) -> Int32).self)
    static let surface = symbol(
        "MTDeviceGetSensorSurfaceDimensions",
        as: (@convention(c) (MTDevice, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32).self)

    static let actuatorCreate = symbol(
        "MTActuatorCreateFromDeviceID", as: (@convention(c) (UInt64) -> Unmanaged<CFTypeRef>?).self)
    static let actuatorOpen = symbol("MTActuatorOpen", as: (@convention(c) (CFTypeRef) -> Int32).self)
    static let actuatorClose = symbol("MTActuatorClose", as: (@convention(c) (CFTypeRef) -> Int32).self)
    static let actuatorActuate = symbol(
        "MTActuatorActuate", as: (@convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32).self)

    static var available: Bool {
        createList != nil && register != nil && unregister != nil && start != nil && stop != nil && familyID != nil
            && surface != nil
    }
}

/// One contact in a frame. Offsets follow the 96-byte record; positions are normalised 0...1, y growing upwards.
struct RawTouch {
    static let stride = 96

    let identifier: Int32
    let state: Int32
    let x: Float
    let y: Float
    let size: Float
    /// The driver's own guess at which finger this is; typing palms and thumbs came out as 7 in the recordings.
    let fingerID: Int32
    /// Contact ellipse axes: fingertips are nearly round, palms and the side of the hand are long ovals.
    let major: Float
    let minor: Float

    init(_ base: UnsafeRawPointer, index: Int) {
        let p = base + index * Self.stride
        identifier = p.loadUnaligned(fromByteOffset: 16, as: Int32.self)
        state = p.loadUnaligned(fromByteOffset: 20, as: Int32.self)
        x = p.loadUnaligned(fromByteOffset: 32, as: Float.self)
        y = p.loadUnaligned(fromByteOffset: 36, as: Float.self)
        size = p.loadUnaligned(fromByteOffset: 48, as: Float.self)
        fingerID = p.loadUnaligned(fromByteOffset: 24, as: Int32.self)
        major = p.loadUnaligned(fromByteOffset: 60, as: Float.self)
        minor = p.loadUnaligned(fromByteOffset: 64, as: Float.self)
    }

    /// States 3 to 6 are a finger on the surface; lower ones hover, 7 lifts off.
    var isTouching: Bool { (3...6).contains(state) }
}

/// What IOKit knows about a multitouch device.
struct TrackpadRecord: Sendable, Equatable {
    let family: Int32
    let width: Int32
    let height: Int32
    let transport: String
    let multitouchID: UInt64
    let product: String

    /// Mos and similar tools add a virtual trackpad that mirrors the real one; it must not be read twice.
    var isVirtual: Bool { transport == "Virtual" }

    static func all() -> [TrackpadRecord] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"), &iterator)
            == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }
        var records: [TrackpadRecord] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue()
            }
            records.append(
                TrackpadRecord(
                    family: (property("Family ID") as? NSNumber)?.int32Value ?? -1,
                    width: (property("Sensor Surface Width") as? NSNumber)?.int32Value ?? 0,
                    height: (property("Sensor Surface Height") as? NSNumber)?.int32Value ?? 0,
                    transport: property("Transport") as? String ?? "",
                    multitouchID: (property("Multitouch ID") as? NSNumber)?.uint64Value ?? 0,
                    product: property("Product") as? String ?? ""))
        }
        return records
    }
}

/// A trackpad Kenar reads, with its framework handle and surface size.
struct Trackpad: @unchecked Sendable {
    let device: MTDevice
    let record: TrackpadRecord

    var key: UInt { UInt(bitPattern: device) }
    var widthMillimetres: Double { Double(record.width) / 100 }
    var heightMillimetres: Double { Double(record.height) / 100 }
}

/// Owns the framework's device array, which keeps the devices alive.
final class TrackpadList: @unchecked Sendable {
    let array: CFArray
    let trackpads: [Trackpad]

    init?() {
        guard Multitouch.available, let list = Multitouch.createList?()?.takeRetainedValue() else { return nil }
        array = list
        let records = TrackpadRecord.all()
        var found: [Trackpad] = []
        for index in 0..<CFArrayGetCount(list) {
            guard let raw = CFArrayGetValueAtIndex(list, index) else { continue }
            let device = UnsafeMutableRawPointer(mutating: raw)
            var family: Int32 = 0
            var width: Int32 = 0
            var height: Int32 = 0
            _ = Multitouch.familyID?(device, &family)
            _ = Multitouch.surface?(device, &width, &height)
            // Match the framework device to its IOKit record by family and surface; skip virtual mirrors.
            guard
                let record = records.first(where: { $0.family == family && $0.width == width && !$0.isVirtual })
                    ?? (records.isEmpty
                        ? TrackpadRecord(
                            family: family, width: width, height: height, transport: "", multitouchID: 0, product: "")
                        : nil),
                width > 0, height > 0
            else { continue }
            found.append(Trackpad(device: device, record: record))
        }
        trackpads = found
    }
}

/// Drives a trackpad's haptic engine directly. The AppKit haptic performer stays silent for an app that is never
/// frontmost, which a menu bar app almost always is. The framework spends an opened handle after one actuation, so
/// every tick opens, actuates and closes again.
final class Actuator: @unchecked Sendable {
    private let reference: CFTypeRef

    init?(multitouchID: UInt64) {
        guard multitouchID != 0, let create = Multitouch.actuatorCreate, Multitouch.actuatorOpen != nil,
            Multitouch.actuatorActuate != nil, Multitouch.actuatorClose != nil,
            let reference = create(multitouchID)?.takeRetainedValue()
        else { return nil }
        self.reference = reference
    }

    @discardableResult
    func actuate(_ waveform: Int32) -> Bool {
        guard let open = Multitouch.actuatorOpen, let actuate = Multitouch.actuatorActuate,
            let close = Multitouch.actuatorClose, open(reference) == 0
        else { return false }
        defer { _ = close(reference) }
        return actuate(reference, waveform, 0, 0, 0) == 0
    }
}
