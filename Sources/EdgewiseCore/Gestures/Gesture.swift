import Foundation

// The gesture pipeline's contract. Everything that reads the trackpad (the engine, calibration, the replay tool)
// feeds frames to one `GesturePipeline` and acts on the `GestureEvent`s it returns. Recognizers behind it are free
// to change; these types are not.

/// Where along the bottom strip a tap landed.
public enum BottomZone: String, Sendable, Codable, Equatable, CaseIterable {
    case left, middle, right
}

/// Which way a flick went, as the finger moved.
public enum SwipeDirection: String, Sendable, Codable, Equatable, CaseIterable {
    case left, right
}

/// A top corner of the trackpad.
public enum Corner: String, Sendable, Codable, Equatable, CaseIterable {
    case topLeft, topRight
}

/// The top-edge slide: a finger rests in the top strip until it is armed, then slides sideways in steps. For window
/// placement (`TopMode.windowPlacement`) it aims instead: it begins as soon as it is armed and reports its travel in
/// both directions (`aimed`), wherever on the pad it goes, until it lifts.
public enum ScrubEvent: Sendable, Equatable {
    /// The finger rested in the strip long enough; a sideways slide now scrubs (a light tick tells the user).
    case armed
    /// The armed finger started sliding sideways (window placement: it was armed, in the same frame). From here the
    /// pointer stays still until the scrub ends.
    case began
    /// Sideways travel since `began`, millimetres, positive to the right. Sent whenever it changes.
    case moved(Double)
    /// Window placement only: travel from where the finger rested, millimetres, `x` to the right and `y` up. Sent
    /// whenever it changes.
    case aimed(x: Double, y: Double)
    /// The finger lifted after `began`: commit. For window placement a finger that never moved commits too: it chose
    /// the middle.
    case ended
    /// Over without committing: the finger dropped away from the top, a second finger or a click came, or it lifted
    /// while only armed. Always follows `armed` or `began` exactly once. An aiming finger never drops away; it is
    /// cancelled by a second finger, a click, or by staying in the middle too long.
    case cancelled
}

/// What the pipeline recognised in a frame.
public enum GestureEvent: Sendable, Equatable {
    /// A left or right edge slide, with `EdgeRecognizer`'s semantics: touched/released for a resting finger (the
    /// level may show), began/moved/ended for a slide, cancelled with `revert` when an early click or second finger
    /// undoes it.
    case edge(EdgeEvent)
    /// A tap in the bottom strip, decided on the finger's first lifting frame. macOS makes its own click of a tap when
    /// tap-to-click is on; the app takes that click back.
    case bottomTap(BottomZone)
    /// A sideways flick that started in the bottom strip, decided as the finger lifts.
    case bottomFlick(SwipeDirection)
    /// The second tap of a double tap in a top corner, decided as it lifts.
    case cornerDoubleTap(Corner)
    /// The top-edge slide.
    case scrub(ScrubEvent)
}

/// Why a touch did or did not become a gesture, for the log, `--diagnose` and calibration. One verdict per touch that
/// came near a gesture (landed in an edge band, the bottom strip, the top strip or a corner).
public struct GestureVerdict: Sendable, Codable, Equatable {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        case edgeSlide, bottomTap, bottomFlick, topScrub, cornerTap
    }

    public var kind: Kind
    /// Milliseconds on the frame clock, when the verdict was reached.
    public var time: Double
    /// The touch acted.
    public var accepted: Bool
    /// A short machine-readable reason when it did not act ("typing", "palm", "slow" …).
    public var reason: String?
    /// Which edge, zone, corner or direction ("left", "middle", "topRight" …).
    public var label: String?
    /// Numbers worth logging, by name: "startX", "startY" (0...1), "travelMillimetres", "milliseconds",
    /// "sinceKeyMilliseconds", "maxSize", "maxElongation", "liftSpeed" …
    public var numbers: [String: Double]

    public init(
        kind: Kind, time: Double, accepted: Bool, reason: String? = nil, label: String? = nil,
        numbers: [String: Double] = [:]
    ) {
        self.kind = kind
        self.time = time
        self.accepted = accepted
        self.reason = reason
        self.label = label
        self.numbers = numbers
    }
}

/// The settings the pipeline reads.
public struct GestureConfiguration: Sendable, Equatable {
    public var thresholds: GestureThresholds
    /// Which side edges are on; an edge set to `.off` recognises nothing.
    public var leftEdge: Bool
    public var rightEdge: Bool
    public var bottom: BottomSettings
    public var top: TopSettings
    public var corners: CornerSettings

    public init(
        thresholds: GestureThresholds = GestureThresholds(), leftEdge: Bool = true, rightEdge: Bool = true,
        bottom: BottomSettings = BottomSettings(), top: TopSettings = TopSettings(),
        corners: CornerSettings = CornerSettings()
    ) {
        self.thresholds = thresholds
        self.leftEdge = leftEdge
        self.rightEdge = rightEdge
        self.bottom = bottom
        self.top = top
        self.corners = corners
    }

    public init(_ settings: Settings) {
        self.init(
            thresholds: settings.thresholds, leftEdge: settings.edges.left != .off,
            rightEdge: settings.edges.right != .off, bottom: settings.bottom, top: settings.top,
            corners: settings.corners)
    }
}

/// Turns trackpad frames into gestures. A value type: feeding the same frames to two copies gives the same events, so
/// calibration can replay a recording under candidate settings.
///
/// Rules every recognizer behind it keeps:
/// - One touch makes at most one gesture. Edge slides go up and down, scrubs and flicks sideways, taps stay still;
///   whichever claims a touch first owns it and the others let it go.
/// - Nothing acts while a key was pressed recently (`GestureThresholds.keyQuietMilliseconds`, and the stricter
///   `edgeTypingMilliseconds` for a touch that lands in the outermost `edgeTypingBand` of the width: slides, taps,
///   flicks and corner taps alike), with a physical click down, or for a palm. A key pressed while a touch is down
///   turns that touch down as "typing" (a tap, flick, corner tap, a scrub before it has begun, an edge slide before
///   it has begun); a scrub or slide that already runs carries on.
/// - A lifting contact (`Contact.lifting`) never moves a position and never starts a gesture.
/// - Every touch that came near a gesture leaves a `GestureVerdict`.
public struct GesturePipeline: Sendable {
    // How a touch is owned (one touch, at most one gesture):
    // - The touch decides by where it lands and how it moves first. Edge slides (up and down in a side band) are
    //   decided by `EdgeRecognizer` alone; once one runs, no other recogniser takes any touch that landed under it
    //   (taps, flicks and scrubs see `sliding`), and an edge slide that claims a contact cancels its armed scrub.
    // - While a scrub runs, no edge slide starts, and while an edge slide runs no scrub starts. A scrub that began owns
    //   its contact: it is no longer an edge candidate and a corner tap on it is void, but it stays visible to the
    //   edge recogniser as a second finger. A scrub that was only armed lets go when it lifts; the touch may still
    //   have been a tap.
    // - A second finger stops a scrub: any other contact in the top half, or one in the lower half that moves as far
    //   as the scrub's own activation distance (a thumb or palm resting there, not moving, is no second finger).
    // - Taps and flicks are decided on the lifting frame; a touch that moved sideways far enough to be judged as a
    //   flick is no tap: a tap moves at most 2 mm, a flick at least 4.5 mm. A flick starts in the bottom strip, where
    //   taps land, so tap and flick are told apart by movement, not by where they land. The top strip is apart from both; where an edge band overlaps a zone (the corners) each candidate may
    //   log its own verdict, but only the first to claim the touch acts.
    // - Typing, a click or a second finger turn every candidate down.
    // - A side whose edge is off never starts a slide from the contacts that landed in its band, but they stay visible
    //   to the other side as second fingers.
    // - A contact id that was reported lifting and comes back touching is not a new touch-down.
    private var engine: PipelineEngine

    public var configuration: GestureConfiguration { engine.configuration }
    public let surface: Surface

    public init(configuration: GestureConfiguration, surface: Surface) {
        self.surface = surface
        engine = PipelineEngine(configuration: configuration, surface: surface)
    }

    /// Feeds one frame; returns what it completed or advanced, in order.
    public mutating func feed(_ frame: Frame) -> [GestureEvent] {
        engine.feed(frame)
    }

    /// Ends everything in flight (sleep, a settings change, the trackpad going away), returning the cancellations.
    public mutating func reset() -> [GestureEvent] {
        engine.reset()
    }

    /// Verdicts reached since the last call.
    public mutating func drainVerdicts() -> [GestureVerdict] {
        engine.drainVerdicts()
    }

    /// Takes new settings. Touches in flight are ended first (their cancellations are returned).
    public mutating func apply(_ configuration: GestureConfiguration) -> [GestureEvent] {
        engine.apply(configuration)
    }

    /// The contact that owns a running slide or scrub; the app keeps the pointer still while there is one.
    public var claimedContactID: Int? { engine.claimedContactID }

    /// How long the running edge slide's finger rested before moving (milliseconds), for the first move's speed.
    public var activationLead: Double { engine.activationLead }

    /// A finger is down in the bottom strip and still looks like a tap: the click macOS makes when it lifts belongs to
    /// Edgewise.
    public var isHoldingBottomTap: Bool { engine.isHoldingBottomTap }

    /// No finger is being tracked.
    public var isIdle: Bool { engine.isIdle }
}
