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

public enum EdgeEvent: Sendable, Equatable {
    /// A finger has rested on an edge for `peekMilliseconds` and may become a slide: time to show the level.
    case touched(Edge)
    /// The touch that sent `touched` lifted or was turned down without becoming a slide.
    case released(Edge)
    case began(Edge)
    /// Vertical movement as a share of the trackpad height; positive is upwards.
    case moved(Edge, Double)
    case ended(Edge)
    /// The slide turned out to be a click or a two-finger gesture; `revert` asks to restore the starting level.
    case cancelled(Edge, revert: Bool)
}

/// Why an edge touch did not become a slide. Raw values are written to the diagnostics log.
public enum EdgeRejection: String, Sendable, Codable, Equatable {
    /// Started just outside the band (within `nearMissBand`); recorded only to tune the band.
    case outsideBand
    case button, size, typing, drift, secondFinger, window
    /// Moved diagonally rather than along the edge (the pointer, most likely).
    case diagonal
    /// Activated, then left the edge sideways: ended, and undone when that came early.
    case sideways
    /// Lifted before moving far enough.
    case lifted
    /// Touched down while another slide was running, or another touch activated first.
    case busy
    /// Activated, then grew to palm size or met a click / second finger within the early window: undone.
    case palmGrew, clickUndo, fingerUndo
}

/// The fate of one touch that started on or near an edge, for the diagnostics ring buffer.
public struct EdgeVerdict: Sendable, Equatable, Codable {
    public var time: Double
    public var edge: Edge
    public var startX: Double
    public var startY: Double
    /// nil when the touch became a slide.
    public var rejection: EdgeRejection?
    public var travelMillimetres: Double
    public var driftMillimetres: Double
    public var maxSize: Double
    public var sinceKeyAtTouchDown: Double
    /// Contacts on the pad at touch-down, and how many of them were ignored as resting or palm.
    public var otherContacts: Int
    public var ignoredContacts: Int
    /// From touch-down to the decision.
    public var elapsed: Double
    /// The touch showed the level (the HUD peeked) before this decision; nil in records from older versions.
    public var shownLevel: Bool? = nil
    /// The most elongated the contact got, and the driver's finger class at the decision; nil in older records.
    public var maxElongation: Double? = nil
    public var fingerID: Int? = nil
}

/// Turns multitouch frames into edge slides. Each contact is judged on its own: a slide has to start inside an edge
/// band, move vertically soon after touching down, stay finger-sized and not coincide with typing, a click or another
/// moving finger. Palms and contacts that rested before the touch and stay still are ignored, so a hand resting on
/// the trackpad does not block a slide, and a rejected touch blocks only itself.
public struct EdgeRecognizer: Sendable {
    public var thresholds: GestureThresholds
    public var surface: Surface
    /// Touches starting this close to the outer edge but outside the band are still reported, as `.outsideBand`.
    public var nearMissBand: Double = 0.15
    /// How long a finger rests on an edge before `touched`. Short enough to feel immediate, long enough that a tap,
    /// a pointer passing over the edge or a palm still growing does not flash the HUD.
    public var peekMilliseconds: Double = 120

    private enum State: Sendable, Equatable {
        case other, candidate, rejected, active
    }

    private struct Track: Sendable {
        var id: Int
        var down: Double
        var startX: Double
        var startY: Double
        var x: Double
        var y: Double
        var maxSize: Double
        var maxElongation: Double = 1
        var fingerID = 0
        /// The driver reports this contact lifting: its last positions jitter, so they move nothing.
        var lifting = false
        var edge: Edge?
        var nearEdge: Edge?
        var state: State
        var sinceKey: Double
        /// Where every other contact was when this one touched down.
        var anchors: [Int: (x: Double, y: Double)]
        var reported = false
        /// Sent `touched`; owes a `released` unless it becomes the slide.
        var peeked = false
    }

    private var tracks: [Int: Track] = [:]
    private var active: (id: Int, since: Double)?
    private var verdicts: [EdgeVerdict] = []

    public init(thresholds: GestureThresholds = GestureThresholds(), surface: Surface = .macBookPro14) {
        self.thresholds = thresholds
        self.surface = surface
    }

    public var isActive: Bool { active != nil }

    /// The contact driving the running slide.
    public var activeID: Int? { active?.id }

    /// Milliseconds from touch-down to the frame the running slide began: the first move carries all the travel of
    /// that time, and must be read at that pace, not as one frame's.
    public private(set) var activationLead: Double = 0

    /// No contact is being followed.
    public var isIdle: Bool { tracks.isEmpty }

    public var activeEdge: Edge? { active.flatMap { tracks[$0.id]?.edge } }

    public func edge(atX x: Double) -> Edge? {
        x < thresholds.band ? .left : x > 1 - thresholds.band ? .right : nil
    }

    /// Verdicts since the last call, oldest first.
    public mutating func drainVerdicts() -> [EdgeVerdict] {
        defer { verdicts.removeAll(keepingCapacity: true) }
        return verdicts
    }

    public mutating func reset() -> [EdgeEvent] {
        defer {
            tracks.removeAll()
            active = nil
        }
        if let edge = activeEdge { return [.ended(edge)] }
        return tracks.values.compactMap { $0.peeked ? $0.edge.map(EdgeEvent.released) : nil }
    }

    public mutating func feed(_ frame: Frame) -> [EdgeEvent] {
        var events: [EdgeEvent] = []
        let present = Set(frame.contacts.map(\.id))

        // Lifts.
        for (id, track) in tracks where !present.contains(id) {
            if active?.id == id, let edge = track.edge {
                events.append(.ended(edge))
                active = nil
            } else if track.state == .candidate {
                report(track, .lifted, at: frame.time)
            }
            if track.peeked, active?.id != id, let edge = track.edge { events.append(.released(edge)) }
            tracks[id] = nil
        }

        // Updates and touch-downs.
        for contact in frame.contacts {
            if var track = tracks[contact.id] {
                if contact.lifting {
                    track.lifting = true
                    tracks[contact.id] = track
                    continue
                }
                track.x = contact.x
                track.y = contact.y
                track.maxSize = max(track.maxSize, contact.size)
                track.maxElongation = max(track.maxElongation, contact.elongation)
                track.fingerID = contact.fingerID
                tracks[contact.id] = track
            } else if !contact.lifting {
                touchDown(contact, frame)
            }
        }

        if let current = active, let track = tracks[current.id], let edge = track.edge {
            let early = frame.time - current.since <= thresholds.earlyCancelMilliseconds
            if frame.buttonDown || tracks.values.contains(where: { $0.id != track.id && blocks($0, track) }) {
                tracks[track.id]?.state = .rejected
                active = nil
                if early { report(track, frame.buttonDown ? .clickUndo : .fingerUndo, at: frame.time, force: true) }
                events.append(early ? .cancelled(edge, revert: true) : .ended(edge))
                return events
            }
            let sideways = abs(track.x - track.startX) * surface.widthMillimetres
            let along = abs(track.y - track.startY) * surface.heightMillimetres
            if sideways >= thresholds.sidewaysHardMillimetres
                || (sideways >= thresholds.sidewaysEndMillimetres && sideways >= thresholds.sidewaysTravelShare * along)
            {
                // The finger left the edge: the pointer, or a slide that is over. Undone when it came early.
                tracks[track.id]?.state = .rejected
                active = nil
                let undo = frame.time - current.since <= thresholds.sidewaysUndoMilliseconds
                if undo { report(track, .sideways, at: frame.time, force: true) }
                events.append(undo ? .cancelled(edge, revert: true) : .ended(edge))
                return events
            }
            // A calibrated size cap above the palm line moves the line with it, so an accepted finger is not undone.
            let palmLine = max(thresholds.palmGrowthSize, thresholds.maxContactSize + 0.1)
            if frame.time - current.since <= thresholds.palmGrowthMilliseconds, track.maxSize > palmLine {
                tracks[track.id]?.state = .rejected
                active = nil
                report(track, .palmGrew, at: frame.time, force: true)
                events.append(.cancelled(edge, revert: true))
                return events
            }
            return events + moves()
        }

        let candidates = tracks.values.filter { $0.state == .candidate }.sorted { $0.down < $1.down }
        for candidate in candidates {
            if !candidate.lifting, judge(candidate, frame), let edge = candidate.edge {
                tracks[candidate.id]?.state = .active
                tracks[candidate.id]?.peeked = false
                active = (candidate.id, frame.time)
                activationLead = frame.time - candidate.down
                report(candidate, nil, at: frame.time)
                for other in tracks.values where other.state == .candidate {
                    tracks[other.id]?.state = .rejected
                    report(other, .busy, at: frame.time)
                    events += unpeek(other.id)
                }
                let delta = candidate.y - candidate.startY
                events += [.began(edge), .moved(edge, delta)]
                return events
            }
            if tracks[candidate.id]?.state == .rejected { events += unpeek(candidate.id) }
        }

        // One peek at a time: the oldest finger still resting on an edge, finger-sized, still, and not while typing.
        if !tracks.values.contains(where: \.peeked),
            frame.sinceKeyPress >= thresholds.peekQuietMilliseconds,
            let waiting = tracks.values.filter({ $0.state == .candidate }).min(by: { $0.down < $1.down }),
            frame.time - waiting.down >= peekMilliseconds, let edge = waiting.edge,
            waiting.maxSize <= thresholds.peekMaxSize, !palmShaped(waiting),
            abs(waiting.x - waiting.startX) * surface.widthMillimetres <= thresholds.peekMaxDriftMillimetres
        {
            tracks[waiting.id]?.peeked = true
            events.append(.touched(edge))
        }
        return events
    }

    private mutating func unpeek(_ id: Int) -> [EdgeEvent] {
        guard let track = tracks[id], track.peeked, let edge = track.edge else { return [] }
        tracks[id]?.peeked = false
        return [.released(edge)]
    }

    // MARK: Pieces

    private var lastY: [Int: Double] = [:]

    private mutating func moves() -> [EdgeEvent] {
        guard let current = active, let track = tracks[current.id], let edge = track.edge else { return [] }
        let previous = lastY[track.id] ?? track.y
        lastY = [track.id: track.y]
        let delta = track.y - previous
        return delta == 0 ? [] : [.moved(edge, delta)]
    }

    private mutating func touchDown(_ contact: Contact, _ frame: Frame) {
        let edge = edge(atX: contact.x)
        let near: Edge? = contact.x < nearMissBand ? .left : contact.x > 1 - nearMissBand ? .right : nil
        var track = Track(
            id: contact.id, down: frame.time, startX: contact.x, startY: contact.y, x: contact.x, y: contact.y,
            maxSize: contact.size, edge: edge, nearEdge: near, state: .candidate, sinceKey: frame.sinceKeyPress,
            anchors: Dictionary(uniqueKeysWithValues: tracks.values.map { ($0.id, (x: $0.x, y: $0.y)) }))
        track.maxElongation = contact.elongation
        track.fingerID = contact.fingerID
        tracks[contact.id] = track
        let reason: EdgeRejection? =
            edge == nil ? .outsideBand
            : active != nil ? .busy
            : frame.buttonDown ? .button
            : contact.size > thresholds.maxContactSize ? .size
            : frame.sinceKeyPress < keyQuiet(atX: contact.x) ? .typing
            : nil
        if let reason {
            track.state = edge == nil ? .other : .rejected
            tracks[contact.id] = track
            if near != nil { report(track, reason, at: frame.time) }
        }
    }

    /// True activates. A rejection is reported and the touch set aside; otherwise the touch keeps waiting.
    private mutating func judge(_ track: Track, _ frame: Frame) -> Bool {
        let drift = abs(track.x - track.startX) * surface.widthMillimetres
        let travel = (track.y - track.startY) * surface.heightMillimetres
        // The further in from the outer edge a touch starts, the more travel, and the straighter, it needs.
        let inset = (track.edge == .left ? track.startX : 1 - track.startX) * surface.widthMillimetres
        let (needed, slope) =
            inset > thresholds.deepInsetMillimetres
            ? (thresholds.deepActivationMillimetres, thresholds.deepMaxSlope)
            : inset > thresholds.innerInsetMillimetres
                ? (thresholds.innerActivationMillimetres, thresholds.innerMaxSlope)
                : (thresholds.activationMillimetres, thresholds.maxSlope)
        // The heel of the hand, resting on the edge while typing or pointing, shifts a millimetre or two: it has to
        // travel as far as a deliberate slide plainly does.
        let threshold = palmShaped(track)
            ? max(needed, thresholds.palmActivationMillimetres) : max(needed, thresholds.activationMillimetres)
        // Sideways drift on the way never cuts into what the slope allows at the activation distance.
        let allowance = max(thresholds.slopeFloorMillimetres, slope * max(abs(travel), threshold))
        let reason: EdgeRejection? =
            frame.buttonDown ? .button
            : track.maxSize > thresholds.maxContactSize ? .size
            : frame.sinceKeyPress < keyQuiet(atX: track.startX) ? .typing
            : drift > max(thresholds.maxDriftMillimetres, allowance) ? (abs(travel) >= 1 ? .diagonal : .drift)
            : tracks.values.contains(where: { $0.id != track.id && blocks($0, track) }) ? .secondFinger
            : frame.time - track.down > thresholds.activationWindowMilliseconds ? .window
            : nil
        if let reason {
            tracks[track.id]?.state = .rejected
            report(track, reason, at: frame.time)
            return false
        }
        guard abs(travel) >= threshold else { return false }
        if drift > max(thresholds.slopeFloorMillimetres, slope * abs(travel)) {
            tracks[track.id]?.state = .rejected
            report(track, .diagonal, at: frame.time)
            return false
        }
        lastY = [track.id: track.y]
        return true
    }

    /// The quiet after typing a touch needs: longer at the very outer edge, where typing palms brush the pad.
    private func keyQuiet(atX x: Double) -> Double {
        min(x, 1 - x) < thresholds.edgeTypingBand
            ? max(thresholds.keyQuietMilliseconds, thresholds.edgeTypingMilliseconds) : thresholds.keyQuietMilliseconds
    }

    private func palm(_ track: Track) -> Bool { track.maxSize > thresholds.maxContactSize }

    /// The driver calls it a palm and it is drawn out like one.
    private func palmShaped(_ track: Track) -> Bool {
        track.fingerID == 7 && track.maxElongation >= thresholds.palmElongation
    }

    /// Whether `other` is a real second finger for `track`. Palms, and contacts that touched down well before it and
    /// have stayed still since, are a resting hand.
    private func blocks(_ other: Track, _ track: Track) -> Bool {
        if palm(other) { return false }
        guard other.down <= track.down - thresholds.restingLeadMilliseconds, let anchor = track.anchors[other.id]
        else { return true }
        let moved = hypot(
            (other.x - anchor.x) * surface.widthMillimetres, (other.y - anchor.y) * surface.heightMillimetres)
        return moved > thresholds.restingMoveMillimetres
    }

    private mutating func report(_ track: Track, _ rejection: EdgeRejection?, at time: Double, force: Bool = false) {
        guard let edge = track.edge ?? track.nearEdge, force || !track.reported else { return }
        tracks[track.id]?.reported = true
        let others = track.anchors.keys.compactMap { tracks[$0] }
        verdicts.append(
            EdgeVerdict(
                time: track.down, edge: edge, startX: track.startX, startY: track.startY, rejection: rejection,
                travelMillimetres: (track.y - track.startY) * surface.heightMillimetres,
                driftMillimetres: abs(track.x - track.startX) * surface.widthMillimetres, maxSize: track.maxSize,
                sinceKeyAtTouchDown: track.sinceKey, otherContacts: track.anchors.count,
                ignoredContacts: others.filter { !blocks($0, track) }.count, elapsed: time - track.down,
                shownLevel: track.peeked, maxElongation: track.maxElongation, fingerID: track.fingerID))
        if verdicts.count > 256 { verdicts.removeFirst(verdicts.count - 256) }
    }
}
