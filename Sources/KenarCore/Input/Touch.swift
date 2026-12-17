import Foundation

/// One contact in a multitouch frame, in normalised trackpad coordinates (0...1, y grows upwards).
public struct Contact: Sendable, Equatable {
    public var id: Int
    public var x: Double
    public var y: Double
    /// The framework's contact size; fingers are below about 1, palms above.
    public var size: Double
    /// The driver's finger classification (0 when unknown).
    public var fingerID: Int
    /// Major over minor axis of the contact ellipse (1 is round; 1 when unknown).
    public var elongation: Double
    /// The finger has left the glass and the driver is letting the contact go (its last frame or two).
    public var lifting: Bool

    public init(
        id: Int, x: Double, y: Double, size: Double, fingerID: Int = 0, elongation: Double = 1, lifting: Bool = false
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.size = size
        self.fingerID = fingerID
        self.elongation = elongation
        self.lifting = lifting
    }
}

/// Everything the recognizer needs from one frame.
public struct Frame: Sendable, Equatable {
    /// Milliseconds on a monotonic clock.
    public var time: Double
    /// Contacts that are touching (hovering and lifting contacts left out).
    public var contacts: [Contact]
    /// The primary button is down (a physical click on the trackpad).
    public var buttonDown: Bool
    /// Milliseconds since the last key press anywhere.
    public var sinceKeyPress: Double

    public init(time: Double, contacts: [Contact], buttonDown: Bool = false, sinceKeyPress: Double = .infinity) {
        self.time = time
        self.contacts = contacts
        self.buttonDown = buttonDown
        self.sinceKeyPress = sinceKeyPress
    }
}

/// The physical size of the trackpad surface.
public struct Surface: Sendable, Equatable {
    public var widthMillimetres: Double
    public var heightMillimetres: Double

    public init(widthMillimetres: Double, heightMillimetres: Double) {
        self.widthMillimetres = widthMillimetres
        self.heightMillimetres = heightMillimetres
    }

    /// The 14-inch MacBook Pro trackpad.
    public static let macBookPro14 = Surface(widthMillimetres: 124.8, heightMillimetres: 76.8)
}
