import CoreGraphics
import Foundation

/// The top-edge scrub: a finger lands in the top strip, rests, then slides sideways. Tolerances are v1's measured ones
/// (TopSeek). Frames fed to it have lifting contacts removed, so a contact that is missing has lifted.
struct ScrubTracker: Sendable {
    /// Dropping this far below where the finger landed calls the scrub off (v1: 0.16 of the height, about 12 mm).
    var dropMillimetres = 12.0
    /// Further than this from the top edge is off the strip altogether.
    var leaveMillimetres = 35.0
    var activationMillimetres = 3.0
    /// Vertical travel may be at most this share of the sideways travel (0.75 took a recorded pointer move).
    var straightness = 0.6
    /// The finger may move this little while it rests.
    var restToleranceMillimetres = 1.0
    /// Another contact lower than this share of the height from the top is a resting thumb or palm, not a finger, as
    /// long as it stays put. In the upper half any other contact is a second finger; in the lower half it becomes one
    /// once it has moved `activationMillimetres` from where it was when the scrub's finger landed (or from where it
    /// first appeared, when it came later).
    var restBand = 0.5
    /// An armed finger that has not begun this long after arming was only resting.
    var activationWindowMilliseconds = 800.0
    /// An aiming finger (window placement) that stays in the middle this long after arming was only resting. Longer
    /// than `activationWindowMilliseconds`: holding still and lifting is a choice of its own (the middle), and the
    /// HUD is open while the hand decides.
    var aimWindowMilliseconds = 1500.0
    /// Quiet after typing a landing needs (`GestureThresholds.keyQuietMilliseconds`).
    var keyQuietMilliseconds: Double
    var maximumContactSize: Double
    var surface: Surface

    private enum Phase: Sendable { case resting, armed, began, over }

    private struct Track: Sendable {
        var id: Int
        var down: Double
        var startX: Double
        var startY: Double
        var x: Double
        var y: Double
        var phase = Phase.resting
        var armedAt = 0.0
        var beganX = 0.0
        var lastMoved = 0.0
        /// Window placement: where the finger was when it armed, and its last reported travel from there.
        var restX = 0.0
        var restY = 0.0
        var lastAim = (x: 0.0, y: 0.0)
        /// The aiming finger has left the middle at least once: it is choosing, not resting.
        var aimedAway = false
        /// Landed where an edge slide may start (a side band of an edge that is on): window placement waits for the
        /// finger's first move before it takes it, so a finger resting at the top of an edge can still slide it.
        var onEdge = false
        var maxSize: Double
        var sinceKey: Double
        /// Landed in a corner square: a tap there is the corner's to report, not a near miss for the scrub.
        var inCorner = false
    }

    private var track: Track?
    private var present: Set<Int> = []
    /// Where each contact was when it first showed up (or when the scrub's finger landed): the lower half's rest check.
    private var anchors: [Int: (x: Double, y: Double)] = [:]

    init(thresholds: GestureThresholds, surface: Surface) {
        maximumContactSize = thresholds.maxContactSize
        keyQuietMilliseconds = thresholds.keyQuietMilliseconds
        self.surface = surface
    }

    mutating func configure(thresholds: GestureThresholds) {
        maximumContactSize = thresholds.maxContactSize
        keyQuietMilliseconds = thresholds.keyQuietMilliseconds
    }

    /// The contact whose scrub has begun.
    var beganID: Int? { track.flatMap { $0.phase == .began ? $0.id : nil } }
    var isTracking: Bool { track != nil }

    struct Result: Sendable {
        var events: [ScrubEvent] = []
        var verdicts: [GestureVerdict] = []
        /// Contact and landing (time, x) of a scrub that began in this frame.
        var began: (id: Int, down: Double, x: Double)?
    }

    /// Ends the running touch; a scrub that was armed or began is cancelled.
    mutating func reset() -> [ScrubEvent] {
        defer {
            track = nil
            present = []
            anchors = [:]
        }
        guard let current = track, current.phase == .armed || current.phase == .began else { return [] }
        return [.cancelled]
    }

    private func numbers(_ t: Track, time: Double) -> [String: Double] {
        var values: [String: Double] = [
            "startX": t.startX, "startY": t.startY,
            "travelMillimetres": (t.x - t.startX) * surface.widthMillimetres,
            "riseMillimetres": abs(t.y - t.startY) * surface.heightMillimetres,
            "milliseconds": time - t.down, "maxSize": t.maxSize,
        ]
        if t.sinceKey.isFinite { values["sinceKeyMilliseconds"] = t.sinceKey }
        return values
    }

    private func verdict(_ t: Track, time: Double, reason: String?) -> GestureVerdict {
        GestureVerdict(
            kind: .topScrub, time: time, accepted: reason == nil, reason: reason, label: nil,
            numbers: numbers(t, time: time))
    }

    /// A contact other than the scrub's that has travelled far enough to be a finger and not a resting thumb or palm.
    private func moved(_ contact: Contact) -> Bool {
        guard let anchor = anchors[contact.id] else { return false }
        return hypot(
            (contact.x - anchor.x) * surface.widthMillimetres, (contact.y - anchor.y) * surface.heightMillimetres)
            >= activationMillimetres
    }

    /// Feeds one frame. `edgeClaim` is the contact an edge slide owns; `sliding` is true while one runs. `aims`: the
    /// top edge places windows, so an armed finger aims in two directions instead of sliding sideways. `edgeBands`:
    /// the share of the width at the left and right where an edge slide may start (0 for an edge that is off).
    mutating func feed(
        _ frame: Frame, band: Double, restMilliseconds: Double, cornerMillimetres: Double?, edgeClaim: Int?, sliding: Bool,
        aims: Bool = false, edgeBands: (left: Double, right: Double) = (0, 0)
    )
        -> Result
    {
        let before = present
        present = Set(frame.contacts.map(\.id))
        var result = Result()
        // With nothing followed the anchors follow every contact, so they are where things were at the landing.
        anchors = anchors.filter { present.contains($0.key) }
        for contact in frame.contacts where track == nil || anchors[contact.id] == nil {
            anchors[contact.id] = (contact.x, contact.y)
        }

        if var t = track {
            guard let contact = frame.contacts.first(where: { $0.id == t.id }) else {
                track = nil
                switch t.phase {
                case .began:
                    result.events = [.ended]
                    result.verdicts = [verdict(t, time: frame.time, reason: nil)]
                case .armed where aims:
                    // A finger resting at the top of an edge, lifted without moving: it chose the middle.
                    result.events = [.began, .ended]
                    result.verdicts = [verdict(t, time: frame.time, reason: nil)]
                    result.began = (t.id, t.down, t.startX)
                case .armed:
                    result.events = [.cancelled]
                    result.verdicts = [verdict(t, time: frame.time, reason: "lifted")]
                case .resting:
                    if !t.inCorner { result.verdicts = [verdict(t, time: frame.time, reason: "short")] }
                default: break
                }
                return result
            }
            t.x = contact.x
            t.y = contact.y
            t.maxSize = max(t.maxSize, contact.size)
            if t.phase == .over {
                track = t
                return result
            }
            let others = frame.contacts.contains { $0.id != t.id && (1 - $0.y < restBand || moved($0)) }
            // An aiming finger may go anywhere on the pad: pointing down is one of its choices.
            let aiming = aims && t.phase == .began
            let dropped =
                !aiming
                && ((t.startY - contact.y) * surface.heightMillimetres > dropMillimetres
                    || (1 - contact.y) * surface.heightMillimetres > leaveMillimetres)
            // A key during the touch turns it down until it has begun; once it runs it is the owner's to keep.
            let typing = t.phase != .began && frame.keyPressed(since: t.down)
            let stop: String? =
                edgeClaim == t.id ? "slide" : others ? "secondFinger" : frame.buttonDown ? "button"
                : typing ? "typing"
                : contact.size > maximumContactSize ? "palm" : dropped ? "dropped" : nil
            if let stop {
                // Over without committing; armed or began owes its one `cancelled`.
                if t.phase == .armed || t.phase == .began { result.events = [.cancelled] }
                result.verdicts = [verdict(t, time: frame.time, reason: stop)]
                t.phase = .over
                track = t
                return result
            }
            let travel = (contact.x - t.startX) * surface.widthMillimetres
            let rise = abs(contact.y - t.startY) * surface.heightMillimetres
            switch t.phase {
            case .resting:
                if hypot(travel, rise) > restToleranceMillimetres {
                    // The pointer, moving from the moment the finger landed.
                    result.verdicts = [verdict(t, time: frame.time, reason: "hurried")]
                    t.phase = .over
                } else if frame.time - t.down >= restMilliseconds {
                    t.phase = .armed
                    t.armedAt = frame.time
                    result.events = [.armed]
                    t.restX = contact.x
                    t.restY = contact.y
                    if aims && !t.onEdge {
                        // Window placement begins at once: lifting now chooses the middle, moving chooses a direction.
                        t.phase = .began
                        result.events.append(.began)
                        result.began = (t.id, t.down, t.startX)
                    }
                }
            case .armed where aims:
                // Rested at the top of an edge: the first move decides. Straight along the edge the edge slide has
                // claimed it already (it is fed first, and needs less travel); any other move aims.
                let away = hypot(
                    (contact.x - t.restX) * surface.widthMillimetres, (contact.y - t.restY) * surface.heightMillimetres)
                if away >= activationMillimetres {
                    t.phase = .began
                    result.events = [.began]
                    result.began = (t.id, t.down, t.startX)
                } else if frame.time - t.armedAt > aimWindowMilliseconds {
                    result.events = [.cancelled]
                    result.verdicts = [verdict(t, time: frame.time, reason: "late")]
                    t.phase = .over
                }
            case .armed:
                if abs(travel) >= activationMillimetres && rise <= straightness * abs(travel) {
                    t.phase = .began
                    t.beganX = contact.x
                    result.events = [.began]
                    result.began = (t.id, t.down, t.startX)
                } else if frame.time - t.armedAt > activationWindowMilliseconds {
                    result.events = [.cancelled]
                    result.verdicts = [verdict(t, time: frame.time, reason: "late")]
                    t.phase = .over
                }
            case .began where aims:
                let aim = (
                    x: (contact.x - t.restX) * surface.widthMillimetres,
                    y: (contact.y - t.restY) * surface.heightMillimetres
                )
                if PlacementPad.choice(displacement: CGVector(dx: aim.x, dy: aim.y)) != .middle { t.aimedAway = true }
                if !t.aimedAway && frame.time - t.armedAt > aimWindowMilliseconds {
                    result.events = [.cancelled]
                    result.verdicts = [verdict(t, time: frame.time, reason: "late")]
                    t.phase = .over
                } else if aim != t.lastAim {
                    t.lastAim = aim
                    result.events = [.aimed(x: aim.x, y: aim.y)]
                }
            case .began:
                let moved = (contact.x - t.beganX) * surface.widthMillimetres
                if moved != t.lastMoved {
                    t.lastMoved = moved
                    result.events = [.moved(moved)]
                }
            case .over: break
            }
            track = t
            return result
        }

        // A new touch is followed only when it is the only one in the upper half and lands in the strip. A thumb or
        // palm resting low on the pad does not count.
        let landed = frame.contacts.filter { !before.contains($0.id) && 1 - $0.y <= band }
        guard !landed.isEmpty else { return result }
        let upper = frame.contacts.filter { 1 - $0.y < restBand }
        for contact in landed {
            var t = Track(
                id: contact.id, down: frame.time, startX: contact.x, startY: contact.y, x: contact.x, y: contact.y,
                maxSize: contact.size, sinceKey: frame.sinceKeyPress)
            t.onEdge = contact.x < edgeBands.left || contact.x > 1 - edgeBands.right
            if let size = cornerMillimetres {
                t.inCorner = (1 - contact.y) * surface.heightMillimetres <= size
                    && min(contact.x, 1 - contact.x) * surface.widthMillimetres <= size
            }
            let reason: String? =
                upper.count != 1 || !result.verdicts.isEmpty || track != nil ? "secondFinger"
                : sliding ? "slide" : frame.buttonDown ? "button"
                : frame.sinceKeyPress < keyQuietMilliseconds ? "typing"
                : contact.size > maximumContactSize ? "palm" : nil
            if let reason {
                result.verdicts.append(verdict(t, time: frame.time, reason: reason))
            } else {
                track = t
            }
        }
        return result
    }
}
