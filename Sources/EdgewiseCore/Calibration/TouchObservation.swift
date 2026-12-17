import Foundation

/// One touch (one contact from landing to lift) with what the pipeline made of it. The features come from the frames
/// alone; `fired` and `verdicts` depend on the settings the pipeline ran with.
struct ObservedTouch: Sendable, Equatable {
    var id: Int
    var downTime: Double
    /// The frame the contact first stopped touching (lifting or gone); nil while it is down.
    var liftTime: Double?
    /// The frame the touch was closed on.
    var doneTime: Double = 0
    var startX: Double
    var startY: Double
    var endX: Double
    var endY: Double
    var minX: Double
    var maxX: Double
    var minY: Double
    var maxY: Double
    var maxSize: Double
    var maxElongation: Double
    var sinceKeyAtDown: Double
    /// Label of the frame it landed in; a touch whose label changed on the way is `crossed` and counts for nothing.
    var stepLabel: String
    var crossed = false
    var fired: [CalibrationTarget] = []
    var verdicts: [GestureVerdict] = []

    var duration: Double { (liftTime ?? doneTime) - downTime }

    func extentMillimetres(_ surface: Surface) -> Double {
        hypot((maxX - minX) * surface.widthMillimetres, (maxY - minY) * surface.heightMillimetres)
    }

    func verticalMillimetres(_ surface: Surface) -> Double { (maxY - minY) * surface.heightMillimetres }

    /// A flick of the finger that never was an attempt: under 40 ms and moved less than half a millimetre.
    func isStray(_ surface: Surface) -> Bool { duration < 40 && extentMillimetres(surface) < 0.5 }
}

struct ObservedFire: Sendable, Equatable {
    var time: Double
    var gesture: CalibrationTarget
    var label: String
    var touchID: Int?
    var sinceKeyAtDown: Double
}

/// A `GesturePipeline` plus the bookkeeping that ties its events and verdicts to the touch they belong to.
struct TouchObservation: Sendable {
    private var pipeline: GesturePipeline
    let surface: Surface
    private var open: [ObservedTouch] = []
    /// Contacts that are in the very next frame but began before it, in frames the recording no longer holds.
    private var excludedIDs: Set<Int> = []
    private let skipsIdleFrames: Bool
    private(set) var activeContactID: Int?

    struct Result: Sendable {
        var done: [ObservedTouch] = []
        var fires: [ObservedFire] = []
    }

    /// `skipsIdleFrames` leaves out empty frames while nothing is tracked (the replay in the analysis; nothing in the
    /// pipeline reacts to them).
    init(settings: Settings, surface: Surface, skipsIdleFrames: Bool = false) {
        pipeline = GesturePipeline(configuration: GestureConfiguration(settings), surface: surface)
        self.surface = surface
        self.skipsIdleFrames = skipsIdleFrames
    }

    /// Touches now down no longer count: they began before the step the next frames belong to (a redo, say).
    mutating func markOpenCrossed() {
        for index in open.indices { open[index].crossed = true }
    }

    /// Ids of the touches that are down now.
    var openContactIDs: Set<Int> { Set(open.map(\.id)) }

    /// A replay of a recording where a step restarted with fingers held: those contacts show up in the next frame as
    /// new touches, but they began earlier and count for nothing, as they did live.
    mutating func excludeContactsInNextFrame(_ ids: Set<Int>) {
        excludedIDs.formUnion(ids)
    }

    mutating func feed(_ frame: Frame, label: String) -> Result {
        var result = Result()
        defer { excludedIDs = [] }
        if skipsIdleFrames && frame.contacts.isEmpty && open.isEmpty && pipeline.isIdle {
            activeContactID = nil
            return result
        }
        let events = pipeline.feed(frame)
        let verdicts = pipeline.drainVerdicts()

        var liftedNow: [Int] = []
        var gone: [Int] = []
        for index in open.indices {
            let id = open[index].id
            if label != open[index].stepLabel { open[index].crossed = true }
            guard let contact = frame.contacts.first(where: { $0.id == id }) else {
                if open[index].liftTime == nil {
                    open[index].liftTime = frame.time
                    liftedNow.append(id)
                }
                gone.append(index)
                continue
            }
            if open[index].liftTime != nil { continue }
            if contact.lifting {
                // The driver's last frames of a contact jitter; they move nothing.
                open[index].liftTime = frame.time
                liftedNow.append(id)
                continue
            }
            Self.update(&open[index], with: contact)
        }
        for contact in frame.contacts where !contact.lifting && !open.contains(where: { $0.id == contact.id }) {
            open.append(
                ObservedTouch(
                    id: contact.id, downTime: frame.time, startX: contact.x, startY: contact.y, endX: contact.x,
                    endY: contact.y, minX: contact.x, maxX: contact.x, minY: contact.y, maxY: contact.y,
                    maxSize: contact.size, maxElongation: contact.elongation, sinceKeyAtDown: frame.sinceKeyPress,
                    stepLabel: label, crossed: excludedIDs.contains(contact.id)))
        }

        for verdict in verdicts {
            let index: Int?
            if verdict.kind == .bottomFlick {
                index = lowest(among: liftedNow)
            } else if let x = verdict.numbers["startX"], let y = verdict.numbers["startY"] {
                index = open.lastIndex { $0.startX == x && $0.startY == y }
            } else {
                index = nil
            }
            if let index { open[index].verdicts.append(verdict) }
        }

        for event in events {
            var gesture: CalibrationTarget?
            var index: Int?
            switch event {
            case .edge(.began(let edge)):
                gesture = .edgeSlide(edge)
                index = pipeline.claimedContactID.flatMap { id in open.lastIndex { $0.id == id } }
            case .bottomTap(let zone):
                gesture = .bottomTap(zone)
                index = acceptedVerdictTouch(verdicts, kind: .bottomTap) ?? lowest(among: liftedNow)
            case .bottomFlick(let direction):
                gesture = .bottomFlick(direction)
                index = lowest(among: liftedNow)
            case .cornerDoubleTap(let corner):
                gesture = .cornerDoubleTap(corner)
                index = acceptedVerdictTouch(verdicts, kind: .cornerTap)
            case .scrub(.began):
                gesture = .topScrub
                index = pipeline.claimedContactID.flatMap { id in open.lastIndex { $0.id == id } }
            default:
                break
            }
            guard let gesture else { continue }
            if let index { open[index].fired.append(gesture) }
            result.fires.append(
                ObservedFire(
                    time: frame.time, gesture: gesture, label: label, touchID: index.map { open[$0].id },
                    sinceKeyAtDown: index.map { open[$0].sinceKeyAtDown } ?? .infinity))
        }

        for index in gone.reversed() {
            var touch = open.remove(at: index)
            touch.doneTime = frame.time
            result.done.insert(touch, at: 0)
        }
        activeContactID = pipeline.claimedContactID ?? (pipeline.isHoldingBottomTap ? lowestLive() : nil)
        return result
    }

    private static func update(_ touch: inout ObservedTouch, with contact: Contact) {
        touch.endX = contact.x
        touch.endY = contact.y
        touch.minX = min(touch.minX, contact.x)
        touch.maxX = max(touch.maxX, contact.x)
        touch.minY = min(touch.minY, contact.y)
        touch.maxY = max(touch.maxY, contact.y)
        touch.maxSize = max(touch.maxSize, contact.size)
        touch.maxElongation = max(touch.maxElongation, contact.elongation)
    }

    private func lowest(among ids: [Int]) -> Int? {
        open.indices.filter { ids.contains(open[$0].id) }.min { open[$0].startY < open[$1].startY }
    }

    private func lowestLive() -> Int? {
        open.filter { $0.liftTime == nil }.min { $0.startY < $1.startY }?.id
    }

    private func acceptedVerdictTouch(_ verdicts: [GestureVerdict], kind: GestureVerdict.Kind) -> Int? {
        for verdict in verdicts where verdict.kind == kind && verdict.accepted {
            if let x = verdict.numbers["startX"], let y = verdict.numbers["startY"],
                let index = open.lastIndex(where: { $0.startX == x && $0.startY == y })
            {
                return index
            }
        }
        return nil
    }
}

/// What one attempt came to: one touch, or in the corner step the two taps of a double tap.
struct AttemptGroup: Sendable, Equatable {
    var touches: [ObservedTouch]
    var fired: [CalibrationTarget] { touches.flatMap(\.fired) }
}

/// Turns the touches of one step into attempts, from the frames alone (never from the settings) so every settings
/// replay of a recording sees the same attempts.
struct AttemptGrouper: Sendable {
    /// Two corner taps this close (down after the first one's lift) belong to one double tap.
    static let pairWindow = 600.0

    let step: CalibrationStep
    let surface: Surface
    private var pending: ObservedTouch?

    init(step: CalibrationStep, surface: Surface) {
        self.step = step
        self.surface = surface
    }

    func counts(_ touch: ObservedTouch) -> Bool {
        guard touch.stepLabel == step.rawValue, !touch.crossed, !touch.isStray(surface) else { return false }
        switch step {
        // An edge slide is a touch in the outer third of the side it asked for.
        case .rightEdge: return touch.startX >= 2.0 / 3
        case .leftEdge: return touch.startX <= 1.0 / 3
        default: return true
        }
    }

    mutating func add(_ touch: ObservedTouch) -> [AttemptGroup] {
        guard counts(touch) else { return [] }
        guard step == .cornerTaps else { return [AttemptGroup(touches: [touch])] }
        var out: [AttemptGroup] = []
        if let first = pending {
            let gap = touch.downTime - (first.liftTime ?? first.doneTime)
            if gap <= Self.pairWindow && (first.startX < 0.5) == (touch.startX < 0.5) {
                pending = nil
                return [AttemptGroup(touches: [first, touch])]
            }
            out.append(AttemptGroup(touches: [first]))
        }
        pending = touch
        return out
    }

    /// Lets a lone corner tap go once no second one can still come.
    mutating func flush(now: Double) -> [AttemptGroup] {
        guard let first = pending, now - (first.liftTime ?? first.doneTime) > Self.pairWindow else { return [] }
        pending = nil
        return [AttemptGroup(touches: [first])]
    }
}

/// Says in plain words what became of an attempt.
enum CalibrationJudge {
    static func outcome(
        of group: AttemptGroup, target: CalibrationTarget, settings: Settings, surface: Surface
    ) -> CalibrationAttempt.Outcome {
        let fired = group.fired
        if fired.contains(target) { return .hit }
        if let other = fired.first { return .falseTrigger(name(of: other, settings: settings)) }
        return .missed(reason: reason(of: group, target: target, settings: settings, surface: surface))
    }

    static func name(of gesture: CalibrationTarget, settings: Settings) -> String {
        switch gesture {
        case .edgeSlide(let edge):
            switch settings.edges.action(for: edge) {
            case .volume: return "Volume slide"
            case .brightness: return "Brightness slide"
            case .off: return "Edge slide"
            }
        case .bottomTap(let zone): return "Bottom tap (\(zone.rawValue))"
        case .bottomFlick(let direction): return "Bottom flick (\(direction.rawValue))"
        case .topScrub: return "Top edge slide"
        case .cornerDoubleTap(let corner): return "Corner double tap (\(corner == .topLeft ? "left" : "right"))"
        }
    }

    private static func kind(of target: CalibrationTarget) -> GestureVerdict.Kind {
        switch target {
        case .edgeSlide: .edgeSlide
        case .bottomTap: .bottomTap
        case .bottomFlick: .bottomFlick
        case .topScrub: .topScrub
        case .cornerDoubleTap: .cornerTap
        }
    }

    static func reason(
        of group: AttemptGroup, target: CalibrationTarget, settings: Settings, surface: Surface
    ) -> String {
        let wanted = kind(of: target)
        var onlySingle = false
        for touch in group.touches.reversed() {
            for verdict in touch.verdicts.reversed() where verdict.kind == wanted && !verdict.accepted {
                guard let raw = verdict.reason else { continue }
                if raw == "single" {
                    onlySingle = true
                    continue
                }
                return plain(raw, kind: wanted)
            }
        }
        if onlySingle { return "Only one tap, a double tap needs two" }
        guard let touch = group.touches.last else { return "Not recognised" }
        switch target {
        case .edgeSlide: return "Started too far from the edge"
        case .bottomTap:
            return touch.startY > settings.bottom.stripHeight ? "Landed above the bottom strip" : "Not recognised as a tap"
        case .bottomFlick:
            return touch.startY > settings.bottom.stripHeight ? "Started above the bottom strip" : "Not recognised as a flick"
        case .topScrub:
            return 1 - touch.startY > settings.top.band ? "Landed too far from the top edge" : "Not recognised"
        case .cornerDoubleTap: return "Landed outside the corner"
        }
    }

    private static func plain(_ raw: String, kind: GestureVerdict.Kind) -> String {
        switch raw {
        case "outsideBand": return "Started too far from the edge"
        case "button": return "Pressed down"
        case "size", "palm": return "Touch too large"
        case "typing": return "Too soon after typing"
        case "drift", "diagonal": return "Moved sideways too much"
        case "secondFinger", "fingerUndo": return "Second finger"
        case "window": return "Rested too long before moving"
        case "sideways": return "Slid out sideways"
        case "lifted": return kind == .topScrub ? "Lifted before sliding" : "Moved too little"
        case "busy": return "Another touch was active"
        case "palmGrew": return "Touch grew too large"
        case "clickUndo": return "Clicked while sliding"
        case "moved": return "Moved too much for a tap"
        case "slow": return kind == .bottomFlick ? "Too slow for a flick" : "Too slow for a tap"
        case "slide": return "Part of another slide"
        case "cooldown": return "Too soon after the last one"
        case "wandered": return "Wandered up and down"
        case "short": return kind == .topScrub ? "Did not rest long enough" : "Too short for a flick"
        case "long": return "Too long for a flick"
        case "crooked": return "Not straight sideways"
        case "stopped": return "Slowed down before lifting"
        case "dropped": return "Slid away from the top"
        case "hurried": return "Moved before resting"
        case "late": return "Waited too long to slide"
        default: return "Not recognised"
        }
    }
}
