import Foundation

/// Which edge of the trackpad.
public enum Edge: String, Codable, Sendable, CaseIterable {
    case left, right
}

/// What sliding along an edge controls.
public enum EdgeAction: String, Codable, Sendable, CaseIterable {
    case volume, brightness, off
}

/// Strength of a haptic tick on the trackpad.
public enum HapticStrength: String, Codable, Sendable, CaseIterable {
    case light, medium, strong
}

/// The thresholds that decide when a touch on an edge becomes a slide. Defaults come from recorded sessions:
/// replayed, 39 of 42 deliberate slides activated and 1 of 77 taps, clicks, drags, palms and scrolls did.
public struct GestureThresholds: Codable, Sendable, Equatable {
    /// Share of the trackpad width on each side where a slide has to start.
    public var band: Double = 0.10
    /// Vertical travel that turns a touch into a slide.
    public var activationMillimetres: Double = 1.5
    /// A touch that rests longer than this before moving is a resting hand, not a slide.
    public var activationWindowMilliseconds: Double = 600
    /// Sideways drift allowed before activation.
    public var maxDriftMillimetres: Double = 2.0
    /// Contact size above this is a palm or a thumb. Fingers measured 0.3 to 0.95, palms 1.2 to 5.
    public var maxContactSize: Double = 1.2
    /// A contact the driver classes as a palm (class 7) and at least this elongated (major over minor axis) is the
    /// heel of the hand, however small: 51 of the 82 slides on 2026-12-14 were such contacts at the very left edge,
    /// 1.65-3.1 long and moving 1.5-2 mm, while deliberate slides in the recordings stayed at 1.1-1.6 (2 of 37 at
    /// 2.2). Such a contact needs `palmActivationMillimetres` of travel instead of the usual few.
    public var palmElongation: Double = 1.65
    public var palmActivationMillimetres: Double = 8
    /// No slide starts this soon after the last key press. Gaps between keys while typing reached 700 ms.
    public var keyQuietMilliseconds: Double = 800
    /// A touch this close to the outer edge (share of the width) is where a typing palm brushes the pad: 92 % of the
    /// touches rejected as typing started there, against 37 % of deliberate slides (author's recordings, 2026-12-13).
    public var edgeTypingBand: Double = 0.015
    /// Such a touch needs this much quiet after the last key press: typing palms landed up to ~1 s after a key.
    public var edgeTypingMilliseconds: Double = 1250
    /// The level shows for a resting finger only when no key was pressed for this long, so a palm settling while
    /// typing never flashes it. A slide still shows it at once.
    public var peekQuietMilliseconds: Double = 2000
    /// A resting contact larger than this, or one drifting sideways more than this, does not show the level: palms
    /// grow past it, and a pointer crossing the edge drifts.
    public var peekMaxSize: Double = 1.0
    public var peekMaxDriftMillimetres: Double = 1.0
    /// A click or a second finger this soon after activation undoes the slide.
    public var earlyCancelMilliseconds: Double = 150
    /// Another contact that touched down at least this long before a touch, and has not moved since, is a resting
    /// hand or thumb and does not block it.
    public var restingLeadMilliseconds: Double = 300
    /// How far such a resting contact may move while the touch is judged before it counts as a second finger.
    public var restingMoveMillimetres: Double = 1.0
    /// A slide whose contact grows beyond this size soon after activation was a palm landing; it is undone.
    public var palmGrowthSize: Double = 1.3
    public var palmGrowthMilliseconds: Double = 250
    /// Sideways drift a touch may have at activation, as a share of its vertical travel (never less than
    /// `slopeFloorMillimetres`): a pointer moved up and across the edge is diagonal. Deliberate slides reached 0.75
    /// in the calibration recordings; pointer moves that set the volume off reached 1.0 (author's recordings, 2026-12-13).
    public var maxSlope: Double = 0.8
    public var slopeFloorMillimetres: Double = 0.6
    /// A touch that starts further in than this from the outer edge (mm) is more often the pointer: it needs more
    /// vertical travel, and straighter. 55 of 66 deliberate slides started within 4 mm of the edge.
    public var innerInsetMillimetres: Double = 5
    public var innerActivationMillimetres: Double = 2.5
    public var innerMaxSlope: Double = 0.5
    /// Further in still, the touch has to go nearly straight up or down for a while.
    public var deepInsetMillimetres: Double = 10
    public var deepActivationMillimetres: Double = 4
    public var deepMaxSlope: Double = 0.2
    /// A running slide whose finger leaves the edge by this much sideways ends; within `sidewaysUndoMilliseconds` of
    /// its start it is undone. Deliberate slides moved at most 7.3 mm sideways, but a long push drifts more: one of
    /// 41.7 mm drifted 8.2 mm (2026-12-13), so the drift must also be a fair share of the travel
    /// (`sidewaysTravelShare`), up to a hard limit.
    public var sidewaysEndMillimetres: Double = 8
    public var sidewaysTravelShare: Double = 0.35
    public var sidewaysHardMillimetres: Double = 20
    public var sidewaysUndoMilliseconds: Double = 500

    public init() {}
}

public struct EdgeSettings: Codable, Sendable, Equatable {
    public var left: EdgeAction = .brightness
    public var right: EdgeAction = .volume
    /// Share of the level one full-height slide covers; 1 means the usable height spans 0 to 100 %.
    public var sensitivity: Double = 1.0
    /// Slide down to raise the level instead of up.
    public var inverted = false

    public init() {}

    public func action(for edge: Edge) -> EdgeAction {
        edge == .left ? left : right
    }
}

public struct FeedbackSettings: Codable, Sendable, Equatable {
    public var haptics = true
    public var strength: HapticStrength = .medium
    /// A tick every this many percent; 0 turns detents off. Ends of the range always tick.
    public var detentPercent: Int = 10
    public var tickOnStart = true

    public init() {}
}

/// Where the level HUD appeared on the screen. The HUD now always sits in one place, just above the Dock, and no longer
/// reads it; it is kept so saved settings still decode.
public enum HUDPosition: String, Codable, Sendable, CaseIterable {
    /// The middle of the screen.
    case centre
    /// Bottom centre, above the Dock and any other bar along the bottom edge.
    case bottom
}

/// How the HUD island's dark Liquid Glass looks: the system's regular glass under a black tint, with no frost of its
/// own, so what is behind shows through as colour and soft shapes. The raw values are those of earlier looks, kept so
/// saved settings still decode: `dock` is now the default tint, `lens` the darker one, `clear` the lighter one.
public enum GlassLook: String, Codable, Sendable, CaseIterable {
    /// Frosted: a light black tint (about a quarter) over the system's glass. The default.
    case dock
    /// Smoke: a darker tint, for bright or busy backgrounds.
    case lens
    /// Light: the lightest tint; the most of what is behind shows through.
    case clear
}

public struct AppearanceSettings: Codable, Sendable, Equatable {
    public var showHUD = true
    /// Seconds the HUD stays after the finger lifts.
    public var hideDelay: Double = 1.2
    /// Not used: the HUD always sits just above the Dock. Kept so saved settings still decode.
    public var position: HUDPosition = .bottom
    /// Show the level as soon as a finger rests on an edge, before it slides.
    public var showOnTouch = true
    /// Show the song when it changes, and after a bottom-edge tap or flick.
    public var showSongCard = true
    public var glass: GlassLook = .dock

    public init() {}
}

/// The keyboard's volume and brightness keys.
public struct KeySettings: Codable, Sendable, Equatable {
    /// Edgewise handles the keys itself and shows its own HUD in place of the system's. Needs Accessibility access.
    public var handleMediaKeys = true
    /// Share of the range one key press moves; Option-Shift moves a fifth of it.
    public var stepPercent = 5

    public init() {}
}

/// How the sliders feel: where they settle, and the safety limits.
public struct FeelSettings: Codable, Sendable, Equatable {
    /// White luminance, in nits, a slow brightness slide settles on.
    public var brightnessDetents = [100, 200, 300, 400]
    /// Nits inside the boost a slow slide settles on.
    public var boostDetents = [800, 1000, 1200]
    /// Settling on detents; off makes brightness fully continuous with the periodic ticks instead. Off by default: the
    /// owner found brightness that holds at each stop for 3 mm of travel not smooth.
    public var magnets = false
    /// With headphones, a volume slide or key that starts below this percentage stops at it; 0 turns it off.
    public var headphoneLimit = 70
    /// The boost turns off, and will not snap in, on battery below this percentage; 0 turns the rule off.
    public var boostMinimumBattery = 20

    public init() {}
}

extension FeelSettings {
    private enum CodingKeys: String, CodingKey {
        case brightnessDetents, boostDetents, magnets, headphoneLimit, boostMinimumBattery
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func nits(_ list: [Int], _ range: ClosedRange<Int>) -> [Int] {
            Array(Set(list.filter { range.contains($0) })).sorted()
        }
        brightnessDetents = nits(c.value(.brightnessDetents, brightnessDetents), 5...1000)
        boostDetents = nits(c.value(.boostDetents, boostDetents), 500...1590)
        magnets = c.value(.magnets, magnets)
        // On the 5 % grid volume moves on, so a slide stops exactly at it.
        headphoneLimit = Int((c.number(.headphoneLimit, Double(headphoneLimit), 0...100) / 5).rounded()) * 5
        boostMinimumBattery = Int(c.number(.boostMinimumBattery, Double(boostMinimumBattery), 0...90))
    }
}

/// Everything the user can set, stored as one JSON object under `storageKey`. Decoding is tolerant: a missing key
/// keeps its default and a number out of range is clamped, so a new field never resets the others.
public struct Settings: Codable, Sendable, Equatable {
    public var enabled = true
    /// Left and right edges: what a vertical slide controls, and how it feels.
    public var edges = EdgeSettings()
    /// When a touch on the left or right edge becomes a slide.
    public var thresholds = GestureThresholds()
    /// The bottom strip: three tap zones and sideways flicks.
    public var bottom = BottomSettings()
    /// The top edge: rest, then slide sideways.
    public var top = TopSettings()
    /// The two top corners: double taps.
    public var corners = CornerSettings()
    /// What each tap, flick and corner does.
    public var bindings = Bindings()
    /// Media control for whatever is playing.
    public var media = MediaSettings()
    public var feedback = FeedbackSettings()
    public var appearance = AppearanceSettings()
    public var keys = KeySettings()
    public var feel = FeelSettings()
    /// The lowest brightness a slide goes to (share of the system range); the panel goes black below about 2 %.
    public var minimumBrightness: Double = 0.02
    /// Extra brightness past the system's maximum on XDR displays.
    public var brightnessBoost = true
    /// When the user last applied a calibration; nil when the defaults were never tuned.
    public var calibratedAt: Date?

    public init() {}

    public static let storageKey = "settings.v2"
    /// Edgewise 1 stored its settings here; read once when `storageKey` is empty.
    public static let legacyStorageKey = "settings.v1"

    public static func decode(_ data: Data?) -> Settings {
        guard let data, let settings = try? JSONDecoder().decode(Settings.self, from: data) else { return Settings() }
        return settings
    }

    /// The settings to start with: the stored v2 settings, else Edgewise 1's carried over, else the defaults. A v2
    /// blob that is present wins even when damaged: it decodes field by field (what is readable is kept, the rest is
    /// default) and the old v1 blob is never mixed in, since it would silently undo everything changed since.
    public static func load(current: Data?, legacy: Data?) -> Settings {
        if let current { return decode(current) }
        if let legacy { return migrated(fromVersion1: legacy) }
        return Settings()
    }

    /// Edgewise 1's settings in the v2 shape. Thresholds, edges, feel, keys, feedback and appearance have the same keys and
    /// decode as they are (the old top-edge seek strip is dropped: the top edge does something else now). The old
    /// `swipe` object maps onto the bottom strip and its bindings.
    public static func migrated(fromVersion1 data: Data) -> Settings {
        var settings = decode(data)
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let swipe = object["swipe"] as? [String: Any]
        else { return settings }
        if let taps = swipe["taps"] as? Bool { settings.bottom.taps = taps }
        if let flicks = swipe["enabled"] as? Bool { settings.bottom.flicks = flicks }
        // Edgewise 1's separate flick zone is gone: flicks start in the bottom strip, like taps.
        if let nextOnRight = swipe["nextOnRight"] as? Bool, !nextOnRight {
            settings.bindings[.bottomFlickLeft] = .nextTrack
            settings.bindings[.bottomFlickRight] = .previousTrack
        }
        return settings
    }

    public func encoded() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(self)
    }
}

// MARK: - Tolerant decoding

// Synthesised decoding fails on any missing key, which would silently reset every setting the first time a new
// field ships. Each type decodes what is present, keeps the default for the rest, and clamps what it reads.

extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }

    func number(_ key: Key, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
        let read = value(key, fallback)
        return read.isFinite ? min(max(read, range.lowerBound), range.upperBound) : fallback
    }
}

extension GestureThresholds {
    private enum CodingKeys: String, CodingKey {
        case band, activationMillimetres, activationWindowMilliseconds, maxDriftMillimetres, maxContactSize
        case keyQuietMilliseconds, earlyCancelMilliseconds, edgeTypingBand, edgeTypingMilliseconds
        case peekQuietMilliseconds, peekMaxSize, peekMaxDriftMillimetres
        case restingLeadMilliseconds, restingMoveMillimetres, palmGrowthSize, palmGrowthMilliseconds
        case palmElongation, palmActivationMillimetres
        case maxSlope, slopeFloorMillimetres
        case innerInsetMillimetres, innerActivationMillimetres, innerMaxSlope
        case deepInsetMillimetres, deepActivationMillimetres, deepMaxSlope
        case sidewaysEndMillimetres, sidewaysTravelShare, sidewaysHardMillimetres, sidewaysUndoMilliseconds
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        band = c.number(.band, band, 0.03...0.2)
        activationMillimetres = c.number(.activationMillimetres, activationMillimetres, 0.5...6)
        activationWindowMilliseconds = c.number(.activationWindowMilliseconds, activationWindowMilliseconds, 200...2000)
        maxDriftMillimetres = c.number(.maxDriftMillimetres, maxDriftMillimetres, 0.5...6)
        maxContactSize = c.number(.maxContactSize, maxContactSize, 0.5...3)
        keyQuietMilliseconds = c.number(.keyQuietMilliseconds, keyQuietMilliseconds, 0...3000)
        earlyCancelMilliseconds = c.number(.earlyCancelMilliseconds, earlyCancelMilliseconds, 0...500)
        edgeTypingBand = c.number(.edgeTypingBand, edgeTypingBand, 0...0.05)
        edgeTypingMilliseconds = c.number(.edgeTypingMilliseconds, edgeTypingMilliseconds, 0...3000)
        peekQuietMilliseconds = c.number(.peekQuietMilliseconds, peekQuietMilliseconds, 0...10000)
        peekMaxSize = c.number(.peekMaxSize, peekMaxSize, 0.3...3)
        peekMaxDriftMillimetres = c.number(.peekMaxDriftMillimetres, peekMaxDriftMillimetres, 0.2...6)
        restingLeadMilliseconds = c.number(.restingLeadMilliseconds, restingLeadMilliseconds, 100...2000)
        restingMoveMillimetres = c.number(.restingMoveMillimetres, restingMoveMillimetres, 0.3...5)
        palmGrowthSize = c.number(.palmGrowthSize, palmGrowthSize, 1...5)
        palmGrowthMilliseconds = c.number(.palmGrowthMilliseconds, palmGrowthMilliseconds, 0...1000)
        palmElongation = c.number(.palmElongation, palmElongation, 1.3...3)
        palmActivationMillimetres = c.number(.palmActivationMillimetres, palmActivationMillimetres, 2...20)
        maxSlope = c.number(.maxSlope, maxSlope, 0.2...2)
        slopeFloorMillimetres = c.number(.slopeFloorMillimetres, slopeFloorMillimetres, 0...3)
        innerInsetMillimetres = c.number(.innerInsetMillimetres, innerInsetMillimetres, 1...10)
        innerActivationMillimetres = c.number(.innerActivationMillimetres, innerActivationMillimetres, 1...8)
        innerMaxSlope = c.number(.innerMaxSlope, innerMaxSlope, 0.1...1.5)
        deepInsetMillimetres = c.number(.deepInsetMillimetres, deepInsetMillimetres, 5...30)
        deepActivationMillimetres = c.number(.deepActivationMillimetres, deepActivationMillimetres, 1...12)
        deepMaxSlope = c.number(.deepMaxSlope, deepMaxSlope, 0.05...1)
        sidewaysEndMillimetres = c.number(.sidewaysEndMillimetres, sidewaysEndMillimetres, 2...30)
        sidewaysTravelShare = c.number(.sidewaysTravelShare, sidewaysTravelShare, 0.1...2)
        sidewaysHardMillimetres = c.number(.sidewaysHardMillimetres, sidewaysHardMillimetres, 5...60)
        sidewaysUndoMilliseconds = c.number(.sidewaysUndoMilliseconds, sidewaysUndoMilliseconds, 0...2000)
    }
}

extension EdgeSettings {
    private enum CodingKeys: String, CodingKey { case left, right, sensitivity, inverted }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        left = c.value(.left, left)
        right = c.value(.right, right)
        sensitivity = c.number(.sensitivity, sensitivity, 0.25...3)
        inverted = c.value(.inverted, inverted)
    }
}

extension FeedbackSettings {
    private enum CodingKeys: String, CodingKey { case haptics, strength, detentPercent, tickOnStart }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        haptics = c.value(.haptics, haptics)
        strength = c.value(.strength, strength)
        detentPercent = min(max(c.value(.detentPercent, detentPercent), 0), 50)
        tickOnStart = c.value(.tickOnStart, tickOnStart)
    }
}

extension AppearanceSettings {
    private enum CodingKeys: String, CodingKey { case showHUD, hideDelay, position, showOnTouch, showSongCard, glass }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showHUD = c.value(.showHUD, showHUD)
        hideDelay = c.number(.hideDelay, hideDelay, 0.2...5)
        position = c.value(.position, position)
        showOnTouch = c.value(.showOnTouch, showOnTouch)
        showSongCard = c.value(.showSongCard, showSongCard)
        glass = c.value(.glass, glass)
    }
}

extension KeySettings {
    private enum CodingKeys: String, CodingKey { case handleMediaKeys, stepPercent }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        handleMediaKeys = c.value(.handleMediaKeys, handleMediaKeys)
        stepPercent = Int(c.number(.stepPercent, Double(stepPercent), 1...25))
    }
}

extension Settings {
    private enum CodingKeys: String, CodingKey {
        case enabled, edges, thresholds, bottom, top, corners, bindings, media, feedback, appearance, keys, feel
        case minimumBrightness, brightnessBoost, calibratedAt
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.value(.enabled, enabled)
        edges = c.value(.edges, edges)
        thresholds = c.value(.thresholds, thresholds)
        bottom = c.value(.bottom, bottom)
        top = c.value(.top, top)
        corners = c.value(.corners, corners)
        bindings = c.value(.bindings, bindings)
        media = c.value(.media, media)
        feedback = c.value(.feedback, feedback)
        appearance = c.value(.appearance, appearance)
        keys = c.value(.keys, keys)
        feel = c.value(.feel, feel)
        minimumBrightness = c.number(.minimumBrightness, minimumBrightness, 0...0.5)
        brightnessBoost = c.value(.brightnessBoost, brightnessBoost)
        calibratedAt = c.value(.calibratedAt, calibratedAt)
    }
}
