import Foundation

/// Why a touch that started on the bottom edge was not a swipe. Raw values go to the log.
public enum SwipeRejection: String, Sendable, Equatable {
    case secondFinger, button, typing, palm, wandered, short, long, crooked, slow, stopped, slide, cooldown
}

/// The outcome of a touch that started on the bottom edge, decided when it lifts.
public struct SwipeVerdict: Sendable, Equatable {
    public var direction: SwipeDirection
    public var rejection: SwipeRejection?
    public var travelMillimetres: Double
    public var milliseconds: Double
    /// Sideways speed over the last moments before the lift, in millimetres a second.
    public var liftSpeed: Double
    /// How far above the bottom edge the finger landed.
    public var startMillimetres: Double = 0
}

/// A quick sideways flick along the bottom edge of the trackpad: one finger, starting low, staying low, straight,
/// and still moving fast when it lifts. Moving the pointer along the bottom of the pad slows down onto its target
/// before the finger lifts; a flick does not, which is what tells the two apart. Decided on lift, so a pointer move
/// that happens to start low is never cut short.
public struct BottomSwipe: Sendable {
    /// Share of the pad height, from the bottom edge, where the flick must start. The pipeline sets it to the bottom
    /// strip (`BottomSettings.stripHeight`); this standalone default only serves the recognizer's own tests. The
    /// recordings fire no flick from as high as 37 mm.
    public var startBand = 0.28
    /// The finger must stay below this share of the height.
    public var ceiling = 0.44

    /// Sets where a flick may start; the finger may rise a little above it on the way.
    public mutating func setZone(_ share: Double) {
        startBand = share
        ceiling = share + 0.16
    }
    /// Longer than this is a pointer stroke rowed across the pad, which can lift while still moving; the author's
    /// flicks measured 5-22 mm.
    public var maximumTravelMillimetres = 40.0
    /// The author's flicks measured 13–17 mm (2026-12-13); what tells a flick from a pointer move is the lift speed.
    public var minimumTravelMillimetres = 9.0
    /// A very quick flick may be shorter: skipping several songs in a row, the author's flicks shrank to 5-7 mm in
    /// 64-104 ms, lifting at 95-140 mm/s (2026-12-13).
    public var quickTravelMillimetres = 5.0
    public var quickMilliseconds = 150.0
    public var quickLiftSpeed = 90.0
    /// Vertical travel may be at most this share of the sideways travel.
    public var straightness = 0.4
    /// How far up and down the finger may wobble on the way.
    public var maximumWobbleMillimetres = 8.0
    public var maximumMilliseconds = 550.0
    /// Sideways speed over the last `liftWindowMilliseconds` before the lift. The author's flicks lift at 28-170 mm/s
    /// (2026-12-13, 32 logged), a pointer move that settles on its target lifts near 0.
    public var minimumLiftSpeed = 35.0
    public var liftWindowMilliseconds = 40.0
    /// No new swipe this soon after one fired.
    public var cooldownMilliseconds = 300.0
    /// The quiet after typing, and the stricter one at the outermost strip (`GestureThresholds.keyQuiet(atX:)`).
    public var thresholds: GestureThresholds
    public var maximumContactSize: Double
    public var surface: Surface

    private struct Track: Sendable {
        var id: Int
        var down: Double
        var startX: Double
        var startY: Double
        var lowestY: Double
        var highestY: Double
        var samples: [(time: Double, x: Double)]
        var rejection: SwipeRejection?
    }

    private var track: Track?
    private var lastFired = -Double.infinity
    /// Contacts on the pad in the previous frame: only a contact that touches down while it is watched can start one.
    private var present: Set<Int> = []

    public init(thresholds: GestureThresholds = GestureThresholds(), surface: Surface = .macBookPro14) {
        self.thresholds = thresholds
        maximumContactSize = thresholds.maxContactSize
        self.surface = surface
    }

    public mutating func reset() {
        track = nil
        present = []
    }

    /// Feeds one frame. `sliding` is true while an edge slide is running; a touch that drove one is never a swipe.
    /// Returns the verdict of a bottom touch that lifted in this frame.
    public mutating func feed(_ frame: Frame, sliding: Bool) -> SwipeVerdict? {
        let before = present
        present = Set(frame.contacts.map(\.id))
        if var current = track {
            guard let contact = frame.contacts.first(where: { $0.id == current.id }) else {
                track = nil
                return verdict(current, at: frame.time)
            }
            if current.rejection == nil {
                current.rejection =
                    frame.contacts.count > 1 ? .secondFinger
                    : frame.buttonDown ? .button
                    : sliding ? .slide
                    : frame.keyPressed(since: current.down) ? .typing
                    : contact.size > maximumContactSize ? .palm
                    : contact.y > ceiling ? .wandered
                    : frame.time - current.down > maximumMilliseconds ? .slow
                    : nil
            }
            current.lowestY = min(current.lowestY, contact.y)
            current.highestY = max(current.highestY, contact.y)
            current.samples.append((frame.time, contact.x))
            if current.samples.count > 64 { current.samples.removeFirst(current.samples.count - 64) }
            track = current
            return nil
        }
        // A new touch is followed only when it is the only one on the pad and starts low.
        guard frame.contacts.count == 1, let contact = frame.contacts.first, !before.contains(contact.id),
            contact.y <= startBand
        else { return nil }
        let rejection: SwipeRejection? =
            frame.buttonDown ? .button
            : sliding ? .slide
            : frame.sinceKeyPress < thresholds.keyQuiet(atX: contact.x) ? .typing
            : contact.size > maximumContactSize ? .palm
            : frame.time - lastFired < cooldownMilliseconds ? .cooldown
            : nil
        track = Track(
            id: contact.id, down: frame.time, startX: contact.x, startY: contact.y, lowestY: contact.y,
            highestY: contact.y, samples: [(frame.time, contact.x)], rejection: rejection)
        return nil
    }

    private mutating func verdict(_ track: Track, at time: Double) -> SwipeVerdict? {
        guard let last = track.samples.last else { return nil }
        let travel = (last.x - track.startX) * surface.widthMillimetres
        // A touch that hardly moved sideways is a tap or a rest, not a near miss worth reporting.
        guard abs(travel) >= minimumTravelMillimetres / 2 else { return nil }
        let wobble = (track.highestY - track.lowestY) * surface.heightMillimetres
        let rise = (track.highestY - track.startY) * surface.heightMillimetres
        let window = track.samples.filter { $0.time >= last.time - liftWindowMilliseconds }
        var speed = 0.0
        if let first = window.first, last.time > first.time {
            speed = abs(last.x - first.x) * surface.widthMillimetres / ((last.time - first.time) / 1000)
        }
        let quick = last.time - track.down <= quickMilliseconds && speed >= quickLiftSpeed
        let rejection =
            track.rejection
            ?? (abs(travel) < (quick ? quickTravelMillimetres : minimumTravelMillimetres) ? .short
                : abs(travel) > maximumTravelMillimetres ? .long
                : max(rise, wobble) > maximumWobbleMillimetres || max(rise, wobble) > straightness * abs(travel)
                    ? .crooked
                : last.time - track.down > maximumMilliseconds ? .slow
                : speed < minimumLiftSpeed ? .stopped
                : nil)
        if rejection == nil { lastFired = time }
        return SwipeVerdict(
            direction: travel > 0 ? .right : .left, rejection: rejection, travelMillimetres: abs(travel),
            milliseconds: last.time - track.down, liftSpeed: speed,
            startMillimetres: track.startY * surface.heightMillimetres)
    }
}
