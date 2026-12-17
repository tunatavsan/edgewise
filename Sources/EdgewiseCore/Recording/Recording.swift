import Foundation

/// A trackpad seen by a recording: its size and which MultitouchSupport family it belongs to (109 is the built-in one).
public struct RecordingDevice: Sendable, Equatable {
    public var family: Int
    public var builtIn: Bool
    public var widthMillimetres: Double
    public var heightMillimetres: Double
    /// Milliseconds on the recording's own clock.
    public var t: Double

    public init(family: Int, builtIn: Bool, widthMillimetres: Double, heightMillimetres: Double, t: Double = 0) {
        self.family = family
        self.builtIn = builtIn
        self.widthMillimetres = widthMillimetres
        self.heightMillimetres = heightMillimetres
        self.t = t
    }

    public var surface: Surface {
        Surface(widthMillimetres: widthMillimetres, heightMillimetres: heightMillimetres)
    }
}

/// One frame of a recording with the labels the recorder put on it.
public struct RecordedFrame: Sendable, Equatable {
    /// The device family the frame came from.
    public var family: Int
    /// The step label, for example `tap` or `ramp-volume#2`.
    public var step: String
    /// The recorder's own clock, milliseconds (the frame's `Frame.time` is the driver's timestamp).
    public var t: Double
    /// The driver's frame counter.
    public var number: Int
    public var frame: Frame

    public init(family: Int = 109, step: String, t: Double = 0, number: Int = 0, frame: Frame) {
        self.family = family
        self.step = step
        self.t = t
        self.number = number
        self.frame = frame
    }
}

/// A line that is neither a device nor a frame (a step starting, a haptic fired, a question answered). Only what every
/// such line has is kept; the recorder's other fields are dropped.
public struct RecordingEvent: Sendable, Equatable {
    public var kind: String
    public var step: String
    public var t: Double
    /// Contact ids the event is about (the `redo` event: fingers still down when a step restarted); empty otherwise.
    public var contacts: [Int]

    public init(kind: String, step: String, t: Double, contacts: [Int] = []) {
        self.kind = kind
        self.step = step
        self.t = t
        self.contacts = contacts
    }
}

/// A run of frames the recorder labelled with one step.
public struct RecordingStep: Sendable, Equatable {
    /// The label as recorded (`ramp-volume#2`).
    public var label: String
    public var frames: [RecordedFrame]

    /// The label without a repeat suffix (`ramp-volume`).
    public var name: String { label.split(separator: "#", maxSplits: 1).first.map(String.init) ?? label }
}

/// A recording in the v1 probe format (`frames.jsonl`): one JSON object per line, either a device (`"event":"device"`),
/// another event, or a frame with `hex` (the 96-byte `TouchRecord`s of its contacts, as hex) and, in the oldest
/// recordings, only `c` (the same contacts as number rows). Frames carry `ts` (driver seconds), `btn` (physical click),
/// `key` (milliseconds since the last key press; left out when none was seen), `step`, `t`, `f` and `dev`.
public struct Recording: Sendable, Equatable {
    public var devices: [RecordingDevice]
    public var events: [RecordingEvent]
    public var frames: [RecordedFrame]
    /// Lines that could not be read (not JSON, or a frame without its mandatory fields).
    public var skippedLines = 0
    /// The settings a calibration session ran under (the gesture-relevant part), so a replay can reproduce its result.
    /// Nil for recordings that carry no such line (every recording made before it existed).
    public var calibrationSettings: Settings?

    /// The event kind of the line that carries `calibrationSettings`.
    public static let calibrationSettingsKind = "calibration-settings"
    /// The event kind a calibration writes when a step restarts while a finger stays on the pad: the contacts listed
    /// were down before the restart and must not count as attempts of the restarted step.
    public static let redoKind = "redo"

    public init(devices: [RecordingDevice] = [], events: [RecordingEvent] = [], frames: [RecordedFrame] = []) {
        self.devices = devices
        self.events = events
        self.frames = frames
    }

    /// The trackpad to replay: the built-in one, else the first device.
    public var primaryDevice: RecordingDevice? { devices.first { $0.builtIn } ?? devices.first }

    /// The frames of one device (the primary one by default) in order, split into steps wherever the label changes.
    public func steps(family: Int? = nil) -> [RecordingStep] {
        let wanted = family ?? primaryDevice?.family ?? 109
        var steps: [RecordingStep] = []
        for recorded in frames where recorded.family == wanted {
            if steps.last?.label == recorded.step {
                steps[steps.count - 1].frames.append(recorded)
            } else {
                steps.append(RecordingStep(label: recorded.step, frames: [recorded]))
            }
        }
        return steps
    }
}

// MARK: Reading

extension Recording {
    public enum ReadError: Error, Equatable { case unreadable(String) }

    public static func read(contentsOf path: String) throws -> Recording {
        guard let data = FileManager.default.contents(atPath: path), let text = String(data: data, encoding: .utf8)
        else { throw ReadError.unreadable(path) }
        return Recording(text: text)
    }

    public init(text: String) {
        self.init()
        for line in text.split(whereSeparator: \.isNewline) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
                skippedLines += 1
                continue
            }
            if let kind = object["event"] as? String {
                if kind == "device" {
                    guard let family = Self.int(object["family"]), let width = Self.number(object["width"]),
                        let height = Self.number(object["height"])
                    else {
                        skippedLines += 1
                        continue
                    }
                    // The recorder stores the size in hundredths of a millimetre.
                    devices.append(
                        RecordingDevice(
                            family: family, builtIn: object["builtIn"] as? Bool ?? false,
                            widthMillimetres: width / 100, heightMillimetres: height / 100,
                            t: Self.number(object["t"]) ?? 0))
                } else if kind == Self.calibrationSettingsKind {
                    if let nested = object["settings"], JSONSerialization.isValidJSONObject(nested),
                        let data = try? JSONSerialization.data(withJSONObject: nested)
                    {
                        calibrationSettings = Settings.decode(data)
                    } else {
                        skippedLines += 1
                    }
                } else {
                    let contacts = (object["contacts"] as? [NSNumber])?.map(\.intValue) ?? []
                    events.append(
                        RecordingEvent(
                            kind: kind, step: object["step"] as? String ?? "", t: Self.number(object["t"]) ?? 0,
                            contacts: contacts))
                }
                continue
            }
            if let frame = Self.frame(object) {
                frames.append(frame)
            } else {
                skippedLines += 1
            }
        }
    }

    private static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
    private static func int(_ value: Any?) -> Int? { (value as? NSNumber).map { $0.intValue } }

    private static func frame(_ object: [String: Any]) -> RecordedFrame? {
        guard let step = object["step"] as? String, let stamp = number(object["ts"]) else { return nil }
        var records: [TouchRecord]
        if let hex = object["hex"] as? String, let data = Self.data(fromHex: hex) {
            records = TouchRecord.decode(data)
        } else if let rows = object["c"] as? [[Double]] {
            // The oldest recordings keep number rows: id, state, x, y, ·, ·, size, major, minor, ·, ·, ·, finger.
            // A short or malformed row is skipped rather than trusted.
            records = rows.compactMap { row in
                guard row.count >= 7, let id = Int32(exactly: row[0]), let state = Int32(exactly: row[1]) else {
                    return nil
                }
                return TouchRecord(
                    identifier: id, state: state, fingerID: row.count > 12 ? Int32(exactly: row[12]) ?? 0 : 0,
                    x: Float(row[2]), y: Float(row[3]), size: Float(row[6]), major: row.count > 8 ? Float(row[7]) : 1,
                    minor: row.count > 8 ? Float(row[8]) : 1)
            }
        } else {
            return nil
        }
        let frame = Frame(
            time: stamp * 1000, contacts: records.compactMap(\.contact),
            buttonDown: (int(object["btn"]) ?? 0) != 0, sinceKeyPress: number(object["key"]) ?? .infinity)
        return RecordedFrame(
            family: int(object["dev"]) ?? 109, step: step, t: number(object["t"]) ?? 0, number: int(object["f"]) ?? 0,
            frame: frame)
    }

    private static func data(fromHex hex: String) -> Data? {
        guard hex.utf8.count.isMultiple(of: 2) else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.utf8.count / 2)
        var high: UInt8?
        for byte in hex.utf8 {
            let nibble: UInt8
            switch byte {
            case 48...57: nibble = byte - 48
            case 97...102: nibble = byte - 87
            case 65...70: nibble = byte - 55
            default: return nil
            }
            if let h = high {
                bytes.append(h << 4 | nibble)
                high = nil
            } else {
                high = nibble
            }
        }
        return Data(bytes)
    }
}

// MARK: Writing

extension Recording {
    /// The recording as `frames.jsonl` text: devices first, then events and frames in the order of their `t`. Every
    /// frame gets `hex` and `c`, so v1 tools read it too. Fields `TouchRecord` does not carry are written as zero.
    public func serialized() -> String {
        enum Line { case event(RecordingEvent), frame(RecordedFrame) }
        var lines = devices.map { device -> String in
            Self.json([
                "event": "device", "step": "start", "t": device.t, "family": device.family, "builtIn": device.builtIn,
                "width": Int((device.widthMillimetres * 100).rounded()),
                "height": Int((device.heightMillimetres * 100).rounded()), "startStatus": 0,
            ])
        }
        if let settings = calibrationSettings, let data = settings.encoded(),
            let nested = try? JSONSerialization.jsonObject(with: data)
        {
            lines.append(Self.json(["event": Self.calibrationSettingsKind, "step": "start", "t": 0, "settings": nested]))
        }
        let merged: [(t: Double, line: Line)] =
            events.map { ($0.t, .event($0)) } + frames.map { ($0.t, .frame($0)) }
        for item in merged.enumerated().sorted(by: { ($0.element.t, $0.offset) < ($1.element.t, $1.offset) }).map(\.element) {
            switch item.line {
            case .event(let event):
                var object: [String: Any] = ["event": event.kind, "step": event.step, "t": event.t]
                if !event.contacts.isEmpty { object["contacts"] = event.contacts }
                lines.append(Self.json(object))
            case .frame(let recorded): lines.append(Self.json(Self.object(recorded)))
            }
        }
        return lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")
    }

    public func write(to path: String) throws {
        try serialized().write(toFile: path, atomically: true, encoding: .utf8)
    }

    private static func json(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
            let text = String(data: data, encoding: .utf8)
        else { return "{}" }
        return text
    }

    private static func object(_ recorded: RecordedFrame) -> [String: Any] {
        let frame = recorded.frame
        var bytes = Data()
        var rows: [[Double]] = []
        for contact in frame.contacts {
            let state: Int32 = contact.lifting ? 5 : 4
            // Elongation is the ratio of the axes; write them as a ten-to-one pair so it survives the round trip.
            let minor = Float(10)
            let major = Float(contact.elongation * 10)
            bytes.append(
                encode(
                    TouchRecord(
                        identifier: Int32(contact.id), state: state, fingerID: Int32(contact.fingerID),
                        x: Float(contact.x), y: Float(contact.y), size: Float(contact.size), major: major,
                        minor: minor),
                    number: recorded.number, stamp: frame.time / 1000))
            rows.append([
                Double(contact.id), Double(state), Double(Float(contact.x)), Double(Float(contact.y)), 0, 0,
                Double(Float(contact.size)), Double(major), Double(minor), 0, 0, 0, Double(contact.fingerID), 1,
                Double(recorded.number),
            ])
        }
        var object: [String: Any] = [
            "step": recorded.step, "t": recorded.t, "ts": frame.time / 1000, "f": recorded.number,
            "dev": recorded.family, "n": frame.contacts.count, "btn": frame.buttonDown ? 1 : 0,
            "hex": bytes.map { String(format: "%02x", $0) }.joined(), "c": rows,
        ]
        if frame.sinceKeyPress.isFinite { object["key"] = frame.sinceKeyPress }
        return object
    }

    /// One 96-byte record at the offsets `TouchRecord` reads: frame number at 0, timestamp at 8, identifier at 16,
    /// state at 20, finger at 24, x at 32, y at 36, size at 48, axes at 60 and 64.
    private static func encode(_ record: TouchRecord, number: Int, stamp: Double) -> Data {
        var data = Data(count: TouchRecord.stride)
        data.withUnsafeMutableBytes { raw in
            raw.storeBytes(of: Int64(number), toByteOffset: 0, as: Int64.self)
            raw.storeBytes(of: stamp, toByteOffset: 8, as: Double.self)
            raw.storeBytes(of: record.identifier, toByteOffset: 16, as: Int32.self)
            raw.storeBytes(of: record.state, toByteOffset: 20, as: Int32.self)
            raw.storeBytes(of: record.fingerID, toByteOffset: 24, as: Int32.self)
            raw.storeBytes(of: Int32(1), toByteOffset: 28, as: Int32.self)
            raw.storeBytes(of: record.x, toByteOffset: 32, as: Float.self)
            raw.storeBytes(of: record.y, toByteOffset: 36, as: Float.self)
            raw.storeBytes(of: record.size, toByteOffset: 48, as: Float.self)
            raw.storeBytes(of: record.major, toByteOffset: 60, as: Float.self)
            raw.storeBytes(of: record.minor, toByteOffset: 64, as: Float.self)
        }
        return data
    }
}
