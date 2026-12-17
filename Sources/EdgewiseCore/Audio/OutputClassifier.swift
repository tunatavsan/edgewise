import Foundation

/// What kind of output a sound device is, from facts the audio system reports. Same cases as the HUD's `OutputKind`,
/// kept here so the rule can be tested without the app.
public enum SoundOutputKind: Sendable, Equatable, CaseIterable {
    case speakers, airPods, headphones, display, external
}

public enum OutputClassifier {
    /// Four-character codes of `kAudioDevicePropertyTransportType`.
    public enum Transport {
        public static let builtIn = fourCharacterCode("bltn")
        public static let bluetooth = fourCharacterCode("blue")
        public static let bluetoothLE = fourCharacterCode("blea")
        public static let usb = fourCharacterCode("usb ")
        public static let hdmi = fourCharacterCode("hdmi")
        public static let displayPort = fourCharacterCode("dprt")
        public static let airPlay = fourCharacterCode("airp")
        public static let thunderbolt = fourCharacterCode("thun")
        public static let aggregate = fourCharacterCode("grup")
        public static let virtual = fourCharacterCode("virt")
    }

    /// `kAudioDevicePropertyDataSource` value the built-in jack reports when headphones are plugged in ('hdpn').
    public static let headphoneSource = fourCharacterCode("hdpn")

    public static func fourCharacterCode(_ text: String) -> UInt32 {
        text.utf8.prefix(4).reduce(0) { ($0 << 8) | UInt32($1) }
    }

    /// AirPods are told apart by name or model identifier only: the transport says Bluetooth for every headset.
    public static func classify(transport: UInt32?, dataSource: UInt32?, name: String, modelUID: String? = nil)
        -> SoundOutputKind
    {
        if name.localizedCaseInsensitiveContains("AirPods") || modelUID?.localizedCaseInsensitiveContains("AirPods") == true {
            return .airPods
        }
        switch transport {
        case Transport.builtIn:
            return dataSource == headphoneSource ? .headphones : .speakers
        case Transport.bluetooth, Transport.bluetoothLE:
            return .headphones
        case Transport.hdmi, Transport.displayPort:
            return .display
        default:
            return .external
        }
    }

    /// Whether a device belongs in the list a scrub steps through: it has output streams and can be the default; hidden
    /// devices (private aggregates apps make for themselves) stay out. An aggregate that is not hidden is one the user
    /// made in Audio MIDI Setup, so it stays in.
    public static func isListable(hasOutputStreams: Bool, hidden: Bool, canBeDefault: Bool) -> Bool {
        hasOutputStreams && !hidden && canBeDefault
    }
}
