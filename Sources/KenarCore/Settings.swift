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
/// replayed, 40 of 42 deliberate slides activated and 1 of 77 taps, clicks, drags, palms and scrolls did.
public struct GestureThresholds: Codable, Sendable, Equatable {
    /// Share of the trackpad width on each side where a slide has to start.
    public var band: Double = 0.10
    /// Share of the trackpad height, from the top edge, where a seek has to start (about 14 mm by default; the
    /// calibration widens it, up to 20 mm, to where the user's finger lands and narrows it only for touches that
    /// would seek by mistake). A finger against the top edge has its centre well below it: the author's seeks landed
    /// 0-15 mm down in use (2026-12-14 18:22). At 23 mm with a lower tier to 31 mm the author found the strip reached
    /// the middle of the pad (2026-12-14 18:27), and at 17 mm asked for 14. A seek only takes hold while Spotify
    /// plays a song it has told Kenar about, so with no music the strip leaves the pointer alone. Set on the Edges
    /// page too.
    public var topBand: Double = 0.18
    /// The widest top strip calibration may choose (about 20 mm).
    public static let maximumTopBand = 0.26
    /// The narrowest top strip: below this, ordinary seeks miss it. A stored value under it came from the first
    /// calibration, which narrowed the strip for sideways pointer moves (2026-12-13), and is replaced by the default.
    public static let minimumTopBand = 0.10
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

/// Where the level HUD appears on the screen under the pointer.
public enum HUDPosition: String, Codable, Sendable, CaseIterable {
    /// The middle of the screen.
    case centre
    /// Bottom centre, above the Dock and any other bar along the bottom edge.
    case bottom
}

/// Which Liquid Glass the HUD is made of. The system's public glass only blurs what is behind a separate window;
/// the Dock's and the lens's glass also bend it at the edges.
public enum GlassLook: String, Codable, Sendable, CaseIterable {
    /// Glossy, tinted, bends the backdrop strongly at the edges, like the Dock.
    case dock
    /// Nearly transparent with a distorted edge, like a magnifying lens.
    case lens
    /// The system's public clear glass: blurs, hardly bends.
    case clear
}

public struct AppearanceSettings: Codable, Sendable, Equatable {
    public var showHUD = true
    /// Seconds the HUD stays after the finger lifts.
    public var hideDelay: Double = 1.2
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
    /// Kenar handles the keys itself and shows its own HUD in place of the system's. Needs Accessibility access.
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
    /// Settling on detents; off makes brightness fully continuous with the periodic ticks instead.
    public var magnets = true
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

public struct Settings: Codable, Sendable, Equatable {
    public var enabled = true
    public var edges = EdgeSettings()
    public var thresholds = GestureThresholds()
    public var feedback = FeedbackSettings()
    public var appearance = AppearanceSettings()
    public var keys = KeySettings()
    public var feel = FeelSettings()
    public var swipe = SwipeSettings()
    /// Lowest brightness a slide can reach, so the screen never goes fully dark.
    public var minimumBrightness: Double = 0.02
    /// Pulling past the top of the brightness range snaps into the XDR boost, up to the panel's peak.
    public var brightnessBoost = true
    /// Set once the user has run a calibration.
    public var calibratedAt: Date?

    public init() {}

    public static let storageKey = "settings.v1"

    public static func decode(_ data: Data?) -> Settings {
        guard let data, let settings = try? JSONDecoder().decode(Settings.self, from: data) else { return Settings() }
        return settings
    }

    public func encoded() -> Data? {
        try? JSONEncoder().encode(self)
    }
}

/// The bottom edge plays music: a tap plays or pauses, a flick along it skips.
public struct SwipeSettings: Codable, Sendable, Equatable {
    /// Flicks skip tracks.
    public var enabled = true
    /// A tap anywhere on the bottom edge plays or pauses.
    public var taps = true
    /// Flicking right plays the next track, flicking left the previous one; off swaps them.
    public var nextOnRight = true
    /// While Spotify is open, taps and flicks go straight to it; otherwise (or off) they are the keyboard's media
    /// keys, which go to whatever is playing.
    public var spotifyDirect = true
    /// Sliding sideways along the top edge moves through Spotify's song.
    public var seek = true
    /// A seek starts only after the finger rests on the top edge for a moment (a light tick), so a pointer move
    /// along the top, which moves at once, never seeks.
    public var seekHold = true
    /// Share of the pad height, from the bottom edge, where a flick must start (about 22 mm). The author found 17 mm
    /// too low and 29 mm too high (2026-12-14); set on the Edges page.
    public var flickZone = 0.28
    public static let flickZoneRange = 0.13...0.45

    public init() {}

    public func command(for direction: SwipeDirection) -> TrackCommand {
        (direction == .right) == nextOnRight ? .next : .previous
    }

    /// Every part of the bottom edge plays or pauses; the zone is kept for the log.
    public func command(for zone: BottomZone) -> TrackCommand {
        .playPause
    }
}

public enum TrackCommand: String, Sendable, Equatable {
    case next, previous, playPause
}

extension SwipeSettings {
    private enum CodingKeys: String, CodingKey {
        case enabled, taps, nextOnRight, spotifyDirect, seek, flickZone, seekHold
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.value(.enabled, enabled)
        taps = c.value(.taps, taps)
        nextOnRight = c.value(.nextOnRight, nextOnRight)
        spotifyDirect = c.value(.spotifyDirect, spotifyDirect)
        seek = c.value(.seek, seek)
        flickZone = c.number(.flickZone, flickZone, Self.flickZoneRange)
        seekHold = c.value(.seekHold, seekHold)
    }
}

// MARK: - Tolerant decoding

// Synthesised decoding fails on any missing key, which would silently reset every setting the first time a new
// field ships. Each type decodes what is present, keeps the default for the rest, and clamps what it reads.

extension KeyedDecodingContainer {
    fileprivate func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }

    fileprivate func number(_ key: Key, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
        let read = value(key, fallback)
        return read.isFinite ? min(max(read, range.lowerBound), range.upperBound) : fallback
    }
}

extension GestureThresholds {
    private enum CodingKeys: String, CodingKey {
        case band, topBand, activationMillimetres, activationWindowMilliseconds, maxDriftMillimetres, maxContactSize
        case keyQuietMilliseconds, earlyCancelMilliseconds, edgeTypingBand, edgeTypingMilliseconds
        case peekQuietMilliseconds, peekMaxSize, peekMaxDriftMillimetres
        case restingLeadMilliseconds, restingMoveMillimetres, palmGrowthSize, palmGrowthMilliseconds
        case palmElongation, palmActivationMillimetres
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        band = c.number(.band, band, 0.03...0.2)
        let storedTop = c.number(.topBand, topBand, 0.04...Self.maximumTopBand)
        topBand = storedTop < Self.minimumTopBand - 1e-9 ? topBand : storedTop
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
        case enabled, edges, thresholds, feedback, appearance, keys, feel, swipe, minimumBrightness, brightnessBoost
        case calibratedAt
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.value(.enabled, enabled)
        edges = c.value(.edges, edges)
        thresholds = c.value(.thresholds, thresholds)
        feedback = c.value(.feedback, feedback)
        appearance = c.value(.appearance, appearance)
        keys = c.value(.keys, keys)
        feel = c.value(.feel, feel)
        swipe = c.value(.swipe, swipe)
        minimumBrightness = c.number(.minimumBrightness, minimumBrightness, 0...0.5)
        brightnessBoost = c.value(.brightnessBoost, brightnessBoost)
        calibratedAt = c.value(.calibratedAt, calibratedAt)
    }
}
