import Foundation

/// The bottom strip of the trackpad: one place for media. A tap acts by where it lands (three zones: left, middle,
/// right); a quick sideways flick starting in the same strip acts by its direction. A tap and a flick differ by
/// movement only (a tap moves at most 2 mm, a flick at least 9 mm sideways). What each does is in `Bindings`.
public struct BottomSettings: Codable, Sendable, Equatable {
    /// Taps in the strip act (by default: back 10 s, play or pause, forward 10 s).
    public var taps = true
    /// Sideways flicks act (by default: previous and next track).
    public var flicks = true
    /// Share of the pad height, from the bottom edge, that a tap must land in and a flick must start in (0.15 is about
    /// 11.5 mm on a 14-inch MacBook Pro). The author's taps landed within it, and their own calibration had put the
    /// flicks' start at 10 mm; the pointer is rarely put down this low. Calibration sets it from both.
    public var stripHeight = 0.15
    public static let stripHeightRange = 0.08...0.32
    /// Share of the pad width taken by the middle zone, centred; the side zones share the rest equally. A third each by
    /// default.
    public var middleWidth = 1.0 / 3.0
    public static let middleWidthRange = 0.2...0.6

    public init() {}

    /// Which zone a tap at `x` (0 at the left edge, 1 at the right) falls in.
    public func zone(atX x: Double) -> BottomZone {
        let side = (1 - middleWidth) / 2
        if x < side { return .left }
        if x > 1 - side { return .right }
        return .middle
    }
}

/// What a one-finger slide along the top edge does. The finger first rests in the strip for a moment (a light tick
/// says it is ready), then slides sideways; a pointer moved along the top moves at once and never triggers it.
public enum TopMode: String, Codable, Sendable, CaseIterable {
    /// Places the window in front: the finger rests, then points like a joystick: left, right, up or down for a
    /// half, a diagonal for a quarter, staying put for the middle (fill, or back again when the window already fills
    /// the screen); lifting places it. Needs Accessibility.
    case windowPlacement
    /// Chooses where the sound goes (the Mac's speakers, AirPods, a display); lifting switches to it.
    case outputDevice
    /// Steps through the open apps, most recent first, shown as a row of icons; lifting switches to the chosen one.
    case appSwitcher
    /// Steps through the tabs of the frontmost app (Control-Tab and Control-Shift-Tab). Needs Accessibility.
    case tabs
    case off
}

public struct TopSettings: Codable, Sendable, Equatable {
    public var mode: TopMode = .windowPlacement
    /// Share of the pad height, from the top edge, the finger must land in (0.18 is about 14 mm, the author's
    /// choice on 2026-12-14; a finger against the top edge has its centre well below it).
    public var band = 0.18
    public static let bandRange = 0.08...0.30
    /// How long the finger must rest, moving less than a millimetre, before sliding sideways counts. The author's
    /// recordings had 2 pointer moves along the top that started a seek without it and none with 200 ms.
    public var restMilliseconds = 200.0
    public static let restRange = 100.0...600.0
    /// Sideways travel per step (one app or one tab).
    public var stepMillimetres = 12.0
    public static let stepRange = 6.0...25.0
    /// Window placement glides the window to its new frame instead of jumping (never under Reduce Motion).
    public var animateWindows = true

    public init() {}
}

/// The two top corners. A corner acts on a double tap: a single tap there is too often a resting thumb or a click.
public struct CornerSettings: Codable, Sendable, Equatable {
    public var enabled = true
    /// Side of the square corner zone, millimetres.
    public var sizeMillimetres = 14.0
    public static let sizeRange = 8.0...25.0
    /// The second tap must come within this long of the first one lifting.
    public var doubleTapMilliseconds = 350.0
    public static let doubleTapRange = 200.0...600.0

    public init() {}
}

/// Media control for whatever app is playing (Spotify, Music, a browser tab, a video player).
public struct MediaSettings: Codable, Sendable, Equatable {
    /// How far one skip tap moves, seconds.
    public var skipSeconds = 10.0
    public static let skipChoices: [Double] = [5, 10, 15, 30]

    public init() {}
}

extension BottomSettings {
    private enum CodingKeys: String, CodingKey { case taps, flicks, stripHeight, middleWidth }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        taps = c.value(.taps, taps)
        flicks = c.value(.flicks, flicks)
        stripHeight = c.number(.stripHeight, stripHeight, Self.stripHeightRange)
        middleWidth = c.number(.middleWidth, middleWidth, Self.middleWidthRange)
    }
}

extension TopSettings {
    private enum CodingKeys: String, CodingKey { case mode, band, restMilliseconds, stepMillimetres, animateWindows }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = c.value(.mode, mode)
        band = c.number(.band, band, Self.bandRange)
        restMilliseconds = c.number(.restMilliseconds, restMilliseconds, Self.restRange)
        stepMillimetres = c.number(.stepMillimetres, stepMillimetres, Self.stepRange)
        animateWindows = c.value(.animateWindows, animateWindows)
    }
}

extension CornerSettings {
    private enum CodingKeys: String, CodingKey { case enabled, sizeMillimetres, doubleTapMilliseconds }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.value(.enabled, enabled)
        sizeMillimetres = c.number(.sizeMillimetres, sizeMillimetres, Self.sizeRange)
        doubleTapMilliseconds = c.number(.doubleTapMilliseconds, doubleTapMilliseconds, Self.doubleTapRange)
    }
}

extension MediaSettings {
    private enum CodingKeys: String, CodingKey { case skipSeconds }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        skipSeconds = c.number(.skipSeconds, skipSeconds, 1...60)
    }
}
