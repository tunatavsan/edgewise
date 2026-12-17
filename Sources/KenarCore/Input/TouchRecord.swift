import Foundation

/// One contact as MultitouchSupport reports it: a 96-byte record, verified on macOS 27 (921 checks in the author's
/// recordings). The live trackpad reader and the recording replay both decode it here, so they cannot disagree.
/// Positions are normalised 0...1 with y growing upwards.
public struct TouchRecord: Sendable, Equatable {
    public static let stride = 96

    public var identifier: Int32
    /// Driver path state: 1-2 hover, 3 touching down, 4 touching, 5-6 lifting, 7 gone.
    public var state: Int32
    /// The driver's guess at which finger this is; typing palms and thumbs came out as 7 in the recordings.
    public var fingerID: Int32
    public var x: Float
    public var y: Float
    public var size: Float
    /// Contact ellipse axes: fingertips are nearly round, palms and the side of the hand long ovals.
    public var major: Float
    public var minor: Float

    public init(
        identifier: Int32, state: Int32, fingerID: Int32, x: Float, y: Float, size: Float, major: Float, minor: Float
    ) {
        self.identifier = identifier
        self.state = state
        self.fingerID = fingerID
        self.x = x
        self.y = y
        self.size = size
        self.major = major
        self.minor = minor
    }

    /// Reads record `index` from a buffer of consecutive records.
    public init(_ base: UnsafeRawPointer, index: Int) {
        let p = base + index * Self.stride
        identifier = p.loadUnaligned(fromByteOffset: 16, as: Int32.self)
        state = p.loadUnaligned(fromByteOffset: 20, as: Int32.self)
        fingerID = p.loadUnaligned(fromByteOffset: 24, as: Int32.self)
        x = p.loadUnaligned(fromByteOffset: 32, as: Float.self)
        y = p.loadUnaligned(fromByteOffset: 36, as: Float.self)
        size = p.loadUnaligned(fromByteOffset: 48, as: Float.self)
        major = p.loadUnaligned(fromByteOffset: 60, as: Float.self)
        minor = p.loadUnaligned(fromByteOffset: 64, as: Float.self)
    }

    /// Decodes every whole record in `data`.
    public static func decode(_ data: Data) -> [TouchRecord] {
        let count = data.count / stride
        guard count > 0 else { return [] }
        return data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return [] }
            return (0..<count).map { TouchRecord(base, index: $0) }
        }
    }

    /// On the glass: touching down, touching or lifting. Hovering and gone contacts are not.
    public var isTouching: Bool { (3...6).contains(state) }

    /// Plausible values: a normalised position, a finite size, a known state. A record that fails this means the
    /// layout changed in a macOS update; the reader then stops rather than act on garbage.
    public var isPlausible: Bool {
        (0...7).contains(state) && x.isFinite && y.isFinite && size.isFinite && major.isFinite && minor.isFinite
            && (-0.1...1.1).contains(x) && (-0.1...1.1).contains(y) && size >= 0 && size < 50
    }

    /// The contact the gesture pipeline sees; nil for a contact that is not on the glass.
    public var contact: Contact? {
        guard isTouching else { return nil }
        return Contact(
            id: Int(identifier), x: Double(x), y: Double(y), size: Double(size), fingerID: Int(fingerID),
            elongation: minor > 0 ? Double(major / minor) : 1, lifting: state >= 5)
    }
}
