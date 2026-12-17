import Foundation

/// The state behind `GesturePipeline`. Internal; the pipeline's public face is in Gesture.swift.
struct PipelineEngine: Sendable {
    var configuration: GestureConfiguration
    let surface: Surface

    private var edge: EdgeRecognizer
    private var scrub: ScrubTracker
    private var strip: TapTracker
    private var corner: TapTracker
    private var swipe: BottomSwipe
    private var verdicts: [GestureVerdict] = []

    /// Contacts a scrub owns: the edge recognizer still sees them (as second fingers) but they are no edge candidates.
    private var scrubOwned: Set<Int> = []
    /// Contacts that landed in a side band whose edge is off: same, they are no candidates but still count.
    private var edgeIgnored: Set<Int> = []
    private var previousIDs: Set<Int> = []
    /// Contact ids the driver reported lifting; a flicker back to touching is not a new touch-down. Forgotten when the
    /// id leaves the frames.
    private var liftingSeen: Set<Int> = []
    private var firstCornerTap: (corner: Corner, lifted: Double)?
    private var lastTapActed = -Double.infinity

    init(configuration: GestureConfiguration, surface: Surface) {
        self.configuration = configuration
        self.surface = surface
        edge = EdgeRecognizer(thresholds: configuration.thresholds, surface: surface)
        scrub = ScrubTracker(thresholds: configuration.thresholds, surface: surface)
        strip = TapTracker(
            region: .bottomStrip(height: configuration.bottom.stripHeight), surface: surface,
            maximumContactSize: configuration.thresholds.maxContactSize)
        corner = TapTracker(
            region: .topCorners(millimetres: configuration.corners.sizeMillimetres), surface: surface,
            maximumContactSize: configuration.thresholds.maxContactSize)
        swipe = BottomSwipe(thresholds: configuration.thresholds, surface: surface)
        swipe.setZone(configuration.bottom.stripHeight)
    }

    var claimedContactID: Int? { edge.activeID ?? scrub.beganID }
    var activationLead: Double { edge.activationLead }
    var isHoldingBottomTap: Bool { configuration.bottom.taps && strip.isHolding }
    var isIdle: Bool { edge.isIdle && previousIDs.isEmpty && !scrub.isTracking && !strip.isTracking }

    mutating func drainVerdicts() -> [GestureVerdict] {
        defer { verdicts.removeAll(keepingCapacity: true) }
        return verdicts
    }

    mutating func reset() -> [GestureEvent] {
        var events = edge.reset().map(GestureEvent.edge)
        events += scrub.reset().map(GestureEvent.scrub)
        strip.reset()
        corner.reset()
        swipe.reset()
        scrubOwned = []
        edgeIgnored = []
        liftingSeen = []
        previousIDs = []
        firstCornerTap = nil
        return events
    }

    mutating func apply(_ new: GestureConfiguration) -> [GestureEvent] {
        let events = reset()
        collectEdgeVerdicts()
        configuration = new
        edge = EdgeRecognizer(thresholds: new.thresholds, surface: surface)
        scrub.configure(thresholds: new.thresholds)
        strip.region = .bottomStrip(height: new.bottom.stripHeight)
        strip.maximumContactSize = new.thresholds.maxContactSize
        corner.region = .topCorners(millimetres: new.corners.sizeMillimetres)
        corner.maximumContactSize = new.thresholds.maxContactSize
        swipe = BottomSwipe(thresholds: new.thresholds, surface: surface)
        swipe.setZone(new.bottom.stripHeight)
        return events
    }

    mutating func feed(_ frame: Frame) -> [GestureEvent] {
        var events: [GestureEvent] = []
        let present = Set(frame.contacts.map(\.id))
        scrubOwned.formIntersection(present)
        edgeIgnored.formIntersection(present)
        liftingSeen.formIntersection(present)
        liftingSeen.formUnion(frame.contacts.filter(\.lifting).map(\.id))
        // Lifting contacts never move a position or start anything: the trackers below see them as gone, and an id
        // that was lifting stays gone until it leaves the frames.
        let live = Frame(
            time: frame.time, contacts: frame.contacts.filter { !liftingSeen.contains($0.id) },
            buttonDown: frame.buttonDown, sinceKeyPress: frame.sinceKeyPress)

        // Edge slides. A side whose edge is off recognises nothing, and a contact a scrub owns is no edge touch; both
        // stay in the frame, so they still count as a second finger for the other edge. While a scrub runs no slide
        // starts.
        let thresholds = configuration.thresholds
        for contact in frame.contacts where !previousIDs.contains(contact.id) && !liftingSeen.contains(contact.id) {
            if (contact.x < thresholds.band && !configuration.leftEdge)
                || (contact.x > 1 - thresholds.band && !configuration.rightEdge)
            {
                edgeIgnored.insert(contact.id)
            }
        }
        events += edge.feed(frame, excluded: scrubOwned.union(edgeIgnored), suspended: scrub.beganID != nil)
            .map(GestureEvent.edge)
        collectEdgeVerdicts()
        let sliding = edge.isActive
        let claim = edge.activeID

        // Top scrub.
        if configuration.top.mode == .off {
            _ = scrub.reset()
        } else {
            let result = scrub.feed(
                live, band: configuration.top.band, restMilliseconds: configuration.top.restMilliseconds,
                cornerMillimetres: configuration.corners.enabled ? configuration.corners.sizeMillimetres : nil, edgeClaim: claim, sliding: sliding,
                aims: configuration.top.mode == .windowPlacement,
                edgeBands: (
                    configuration.leftEdge ? thresholds.band : 0, configuration.rightEdge ? thresholds.band : 0
                ))
            events += result.events.map(GestureEvent.scrub)
            verdicts += result.verdicts
            if let began = result.began {
                scrubOwned.insert(began.id)
                corner.disown(began.id, reason: "scrub")
            }
        }

        // Bottom flicks and taps. A flick is decided on the same frame as a tap, so a touch is one or the other.
        var flicked = false
        if configuration.bottom.flicks, let verdict = swipe.feed(live, sliding: sliding) {
            flicked = true
            let reason = verdict.rejection?.rawValue
            if verdict.rejection == nil { events.append(.bottomFlick(verdict.direction)) }
            verdicts.append(
                GestureVerdict(
                    kind: .bottomFlick, time: frame.time, accepted: reason == nil, reason: reason,
                    label: verdict.direction.rawValue,
                    numbers: [
                        "travelMillimetres": verdict.travelMillimetres, "milliseconds": verdict.milliseconds,
                        "liftSpeed": verdict.liftSpeed, "startMillimetres": verdict.startMillimetres,
                    ]))
        }
        if configuration.bottom.taps {
            for outcome in strip.feed(live, sliding: sliding) where !(flicked && outcome.reason != nil) {
                let zone = configuration.bottom.zone(atX: outcome.startX)
                var reason = outcome.reason
                if reason == nil {
                    reason =
                        outcome.sinceKey < thresholds.keyQuiet(atX: outcome.startX) ? "typing"
                        : outcome.time - lastTapActed < 300 ? "cooldown" : nil
                }
                if reason == nil {
                    lastTapActed = outcome.time
                    events.append(.bottomTap(zone))
                }
                verdicts.append(tapVerdict(.bottomTap, outcome, reason: reason, label: zone.rawValue))
            }
        } else {
            strip.reset()
        }

        // Corner double taps.
        if configuration.corners.enabled {
            for outcome in corner.feed(live, sliding: sliding) {
                let which: Corner = outcome.startX < 0.5 ? .topLeft : .topRight
                var reason = outcome.reason
                if reason == nil, outcome.sinceKey < thresholds.keyQuiet(atX: outcome.startX) { reason = "typing" }
                if reason == nil {
                    if let first = firstCornerTap, first.corner == which,
                        outcome.down - first.lifted <= configuration.corners.doubleTapMilliseconds
                    {
                        firstCornerTap = nil
                        events.append(.cornerDoubleTap(which))
                    } else {
                        firstCornerTap = (which, outcome.time)
                        reason = "single"
                    }
                }
                verdicts.append(tapVerdict(.cornerTap, outcome, reason: reason, label: which.rawValue))
            }
        } else {
            corner.reset()
            firstCornerTap = nil
        }

        previousIDs = present
        return events
    }

    private func tapVerdict(
        _ kind: GestureVerdict.Kind, _ outcome: TapTracker.Outcome, reason: String?, label: String
    ) -> GestureVerdict {
        var numbers: [String: Double] = [
            "startX": outcome.startX, "startY": outcome.startY, "milliseconds": outcome.milliseconds,
            "travelMillimetres": outcome.movementMillimetres, "maxSize": outcome.maxSize,
        ]
        if outcome.sinceKey.isFinite { numbers["sinceKeyMilliseconds"] = outcome.sinceKey }
        return GestureVerdict(
            kind: kind, time: outcome.time, accepted: reason == nil, reason: reason, label: label, numbers: numbers)
    }

    private mutating func collectEdgeVerdicts() {
        for v in edge.drainVerdicts() {
            var numbers: [String: Double] = [
                "startX": v.startX, "startY": v.startY, "travelMillimetres": v.travelMillimetres,
                "driftMillimetres": v.driftMillimetres, "maxSize": v.maxSize, "otherContacts": Double(v.otherContacts),
                "ignoredContacts": Double(v.ignoredContacts), "milliseconds": v.elapsed,
            ]
            if v.sinceKeyAtTouchDown.isFinite { numbers["sinceKeyMilliseconds"] = v.sinceKeyAtTouchDown }
            if let size = v.maxElongation { numbers["maxElongation"] = size }
            if let finger = v.fingerID { numbers["fingerID"] = Double(finger) }
            if let shown = v.shownLevel { numbers["shownLevel"] = shown ? 1 : 0 }
            verdicts.append(
                GestureVerdict(
                    kind: .edgeSlide, time: v.time + v.elapsed, accepted: v.rejection == nil,
                    reason: v.rejection?.rawValue, label: v.edge.rawValue, numbers: numbers))
        }
    }
}
