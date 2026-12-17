import CoreFoundation
import Foundation
import IOKit
import EdgewiseCore

// Bindings to the private MultitouchSupport framework, resolved with dlopen/dlsym so nothing links against it and a
// missing symbol is a report line, not a crash. The touch record layout lives in EdgewiseCore's `TouchRecord`.

typealias MTDevice = UnsafeMutableRawPointer
typealias MTFrameCallback = @convention(c) (MTDevice?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32

struct Multitouch: Sendable {
    static let frameworkPath = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
    static let shared = Multitouch()

    struct SymbolStatus: Sendable {
        let name: String
        let resolved: Bool
        /// Without it the input path cannot work at all.
        let required: Bool
    }

    let createList: (@convention(c) () -> Unmanaged<CFArray>?)?
    let register: (@convention(c) (MTDevice, MTFrameCallback) -> Void)?
    let unregister: (@convention(c) (MTDevice, MTFrameCallback) -> Void)?
    let start: (@convention(c) (MTDevice, Int32) -> Int32)?
    let stop: (@convention(c) (MTDevice) -> Int32)?
    let familyID: (@convention(c) (MTDevice, UnsafeMutablePointer<Int32>) -> Int32)?
    let surface: (@convention(c) (MTDevice, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32)?
    /// Optional: matches a framework device to its IOKit record exactly. Without it, family and size are compared.
    let deviceID: (@convention(c) (MTDevice, UnsafeMutablePointer<UInt64>) -> Int32)?
    let actuatorCreate: (@convention(c) (UInt64) -> Unmanaged<CFTypeRef>?)?
    let actuatorOpen: (@convention(c) (CFTypeRef) -> Int32)?
    let actuatorClose: (@convention(c) (CFTypeRef) -> Int32)?
    let actuatorActuate: (@convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32)?
    /// Every symbol looked up, in order, for `--devices`.
    let symbols: [SymbolStatus]

    private init() {
        let handle = dlopen(Self.frameworkPath, RTLD_LAZY)
        var report: [SymbolStatus] = []
        func find<T>(_ name: String, _ type: T.Type, required: Bool) -> T? {
            let pointer = handle.flatMap { dlsym($0, name) }
            report.append(SymbolStatus(name: name, resolved: pointer != nil, required: required))
            return pointer.map { unsafeBitCast($0, to: type) }
        }
        createList = find("MTDeviceCreateList", (@convention(c) () -> Unmanaged<CFArray>?).self, required: true)
        register = find(
            "MTRegisterContactFrameCallback", (@convention(c) (MTDevice, MTFrameCallback) -> Void).self, required: true)
        unregister = find(
            "MTUnregisterContactFrameCallback", (@convention(c) (MTDevice, MTFrameCallback) -> Void).self,
            required: true)
        start = find("MTDeviceStart", (@convention(c) (MTDevice, Int32) -> Int32).self, required: true)
        stop = find("MTDeviceStop", (@convention(c) (MTDevice) -> Int32).self, required: true)
        familyID = find(
            "MTDeviceGetFamilyID", (@convention(c) (MTDevice, UnsafeMutablePointer<Int32>) -> Int32).self,
            required: true)
        surface = find(
            "MTDeviceGetSensorSurfaceDimensions",
            (@convention(c) (MTDevice, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32).self,
            required: true)
        deviceID = find(
            "MTDeviceGetDeviceID", (@convention(c) (MTDevice, UnsafeMutablePointer<UInt64>) -> Int32).self,
            required: false)
        actuatorCreate = find(
            "MTActuatorCreateFromDeviceID", (@convention(c) (UInt64) -> Unmanaged<CFTypeRef>?).self, required: false)
        actuatorOpen = find("MTActuatorOpen", (@convention(c) (CFTypeRef) -> Int32).self, required: false)
        actuatorClose = find("MTActuatorClose", (@convention(c) (CFTypeRef) -> Int32).self, required: false)
        actuatorActuate = find(
            "MTActuatorActuate", (@convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32).self,
            required: false)
        symbols = report
    }

    /// The symbols the input path cannot do without.
    var inputAvailable: Bool {
        createList != nil && register != nil && unregister != nil && start != nil && stop != nil && familyID != nil
            && surface != nil
    }

    var actuatorAvailable: Bool {
        actuatorCreate != nil && actuatorOpen != nil && actuatorActuate != nil && actuatorClose != nil
    }
}

/// What IOKit knows about a multitouch device.
struct TrackpadRecord: Sendable, Equatable {
    let family: Int32
    /// Sensor surface in hundredths of a millimetre.
    let width: Int32
    let height: Int32
    let transport: String
    let multitouchID: UInt64
    let product: String
    /// The registry entry's ID: a trackpad that was unplugged and plugged in again gets a new one.
    let registryID: UInt64

    /// Mos and similar tools add a virtual trackpad that mirrors the real one; it must not be read twice.
    var isVirtual: Bool { transport == "Virtual" }

    /// The trackpad in the laptop: it sits on the keyboard's internal bus (FIFO or SPI, family 109 on recent models).
    var isBuiltIn: Bool {
        !isVirtual && (transport == "FIFO" || transport == "SPI" || product.localizedCaseInsensitiveContains("Internal")
            || family == 109)
    }

    var surface: Surface {
        Surface(widthMillimetres: Double(width) / 100, heightMillimetres: Double(height) / 100)
    }

    var displayName: String { product.isEmpty ? "Trackpad" : product }

    /// Real trackpads, the built-in one first: the one Edgewise reads and the one whose actuator it drives.
    static func preferred(from records: [TrackpadRecord]) -> TrackpadRecord? {
        let real = records.filter { !$0.isVirtual && $0.width > 0 && $0.height > 0 }
        return real.first(where: \.isBuiltIn) ?? real.first
    }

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
            var registryID: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &registryID)
            records.append(
                TrackpadRecord(
                    family: (property("Family ID") as? NSNumber)?.int32Value ?? -1,
                    width: (property("Sensor Surface Width") as? NSNumber)?.int32Value ?? 0,
                    height: (property("Sensor Surface Height") as? NSNumber)?.int32Value ?? 0,
                    transport: property("Transport") as? String ?? "",
                    multitouchID: (property("Multitouch ID") as? NSNumber)?.uint64Value ?? 0,
                    product: property("Product") as? String ?? "",
                    registryID: registryID))
        }
        return records
    }
}

/// A framework device matched to its IOKit record. The device pointer stays valid while the array it came from lives.
struct TrackpadDevice: @unchecked Sendable {
    let device: MTDevice
    let record: TrackpadRecord
    /// The framework's own answer, when the symbol exists; 0 otherwise.
    let frameworkID: UInt64
}

enum TrackpadCatalog {
    /// The framework's devices that match a real (non-virtual) IOKit record, the built-in one first.
    static func devices(in list: CFArray, records: [TrackpadRecord]) -> [TrackpadDevice] {
        let framework = Multitouch.shared
        var found: [TrackpadDevice] = []
        for index in 0..<CFArrayGetCount(list) {
            guard let raw = CFArrayGetValueAtIndex(list, index) else { continue }
            let device = UnsafeMutableRawPointer(mutating: raw)
            var family: Int32 = 0
            var width: Int32 = 0
            var height: Int32 = 0
            var identifier: UInt64 = 0
            _ = framework.familyID?(device, &family)
            _ = framework.surface?(device, &width, &height)
            let hasID = framework.deviceID?(device, &identifier) == 0 && identifier != 0
            let record: TrackpadRecord?
            if records.isEmpty {
                // IOKit gave nothing: trust the framework alone.
                record = TrackpadRecord(
                    family: family, width: width, height: height, transport: "", multitouchID: 0, product: "",
                    registryID: 0)
            } else if hasID, let exact = records.first(where: { $0.multitouchID == identifier }) {
                record = exact
            } else {
                // No exact ID: family and size, and only when no virtual mirror shares them, so a mirror is never
                // mistaken for the real pad.
                let same = records.filter { $0.family == family && $0.width == width }
                record = same.count == 1 ? same[0] : nil
            }
            guard let record, !record.isVirtual, width > 0, height > 0 else { continue }
            found.append(TrackpadDevice(device: device, record: record, frameworkID: hasID ? identifier : 0))
        }
        return found.filter(\.record.isBuiltIn) + found.filter { !$0.record.isBuiltIn }
    }
}
