import Foundation

/// What the user was asked to do while a stretch of frames was recorded.
public enum CalibrationTask: String, Codable, Sendable, CaseIterable {
    case slideRight, slideLeft, fine, seekTop, flickBottom, tap, click, drag, typing, twoFinger

    /// Slides should activate; everything else should not.
    public var shouldActivate: Bool {
        switch self {
        case .slideRight, .slideLeft, .fine: true
        default: false
        }
    }

    /// Sideways strokes along the top edge should seek; nothing else should.
    public var shouldSeek: Bool { self == .seekTop }

    /// Quick sideways flicks along the bottom edge should skip a track; nothing else should.
    public var shouldFlick: Bool { self == .flickBottom }
}

public struct CalibrationRecording: Sendable {
    public var task: CalibrationTask
    public var frames: [Frame]
    /// Times (ms) of key presses while typing, for the typing rhythm.
    public var keyPresses: [Double]

    public init(task: CalibrationTask, frames: [Frame], keyPresses: [Double] = []) {
        self.task = task
        self.frames = frames
        self.keyPresses = keyPresses
    }
}

public struct CalibrationScore: Sendable, Equatable {
    /// Deliberate slides that activated, out of all deliberate slides.
    public var slidesCaught: Int
    public var slides: Int
    /// Other touches that activated, out of all other touches.
    public var falseStarts: Int
    public var others: Int
}

public struct CalibrationResult: Sendable {
    public var thresholds: GestureThresholds
    public var score: CalibrationScore
    public var defaultScore: CalibrationScore
    /// Contact sizes seen during slides and during typing, for the explanation shown to the user.
    public var fingerSize: Double
    public var palmSize: Double?
    public var typingGap: Double?
    /// Top-edge seeks replayed with the chosen thresholds; nil when the session has no top-edge strokes.
    public var seekScore: CalibrationScore?
    /// The same with the standard top strip, to compare.
    public var defaultSeekScore: CalibrationScore?
    /// How far from the top the user's deliberate seeks landed (90th percentile, mm).
    public var topLanding: Double?
    /// The bottom flick zone from the user's flicks (`SwipeSettings.flickZone`); nil without bottom-edge flicks.
    public var flickZone: Double?
    /// Bottom-edge flicks replayed with that zone, and with the standard one, to compare.
    public var flickScore: CalibrationScore?
    public var defaultFlickScore: CalibrationScore?
    /// How far above the bottom the user's deliberate flicks landed (90th percentile, mm).
    public var bottomLanding: Double?
}

/// Derives personal thresholds from a calibration session and scores them by replaying every recorded touch through
/// the recognizer.
public enum CalibrationAnalysis {
    /// Splits recorded frames into single touch-down-to-lift-off sequences.
    public static func touches(in frames: [Frame]) -> [[Frame]] {
        var sequences: [[Frame]] = []
        var current: [Frame] = []
        for frame in frames {
            if frame.contacts.isEmpty {
                if !current.isEmpty {
                    current.append(frame)
                    sequences.append(current)
                    current = []
                }
            } else {
                current.append(frame)
            }
        }
        if !current.isEmpty { sequences.append(current) }
        return sequences
    }

    public static func score(_ recordings: [CalibrationRecording], thresholds: GestureThresholds, surface: Surface)
        -> CalibrationScore
    {
        var score = CalibrationScore(slidesCaught: 0, slides: 0, falseStarts: 0, others: 0)
        for recording in recordings {
            for sequence in touches(in: recording.frames) {
                let startsOnEdge = sequence.first?.contacts.first.map { contact in
                    contact.x < thresholds.band || contact.x > 1 - thresholds.band
                } ?? false
                var recognizer = EdgeRecognizer(thresholds: thresholds, surface: surface)
                var activated = false
                var reverted = false
                for frame in sequence {
                    for event in recognizer.feed(frame) {
                        if case .began = event { activated = true }
                        if case .cancelled(_, true) = event { reverted = true }
                    }
                }
                let counted = activated && !reverted
                if recording.task.shouldActivate {
                    // Only touches that start on an edge and move are the slides the user made on purpose.
                    guard startsOnEdge, travel(sequence) * surface.heightMillimetres >= 1.0 else { continue }
                    score.slides += 1
                    if counted { score.slidesCaught += 1 }
                } else {
                    score.others += 1
                    if counted { score.falseStarts += 1 }
                }
            }
        }
        return score
    }

    /// Deliberate top-edge strokes (one finger, at least 8 mm sideways, landing in the top half) that seek, and other
    /// touches that would start one. A started seek counts as a false one even when it is called off later: the
    /// pointer already stopped.
    public static func seekScore(_ recordings: [CalibrationRecording], thresholds: GestureThresholds, surface: Surface)
        -> CalibrationScore
    {
        var score = CalibrationScore(slidesCaught: 0, slides: 0, falseStarts: 0, others: 0)
        for recording in recordings {
            for sequence in touches(in: recording.frames) {
                var seek = TopSeek(thresholds: thresholds, surface: surface)
                var began = false
                var ended = false
                for frame in sequence {
                    for event in seek.feed(frame, sliding: false) {
                        if event == .began { began = true }
                        if case .ended = event { ended = true }
                    }
                }
                if recording.task.shouldSeek {
                    guard landing(sequence, surface: surface) != nil else { continue }
                    score.slides += 1
                    if began && ended { score.slidesCaught += 1 }
                } else {
                    score.others += 1
                    if began { score.falseStarts += 1 }
                }
            }
        }
        return score
    }

    /// Deliberate bottom-edge flicks (one finger, at least 5 mm sideways, landing in the bottom half) that fire with
    /// a flick zone of `zone`, and other touches that would fire one.
    public static func flickScore(_ recordings: [CalibrationRecording], zone: Double, thresholds: GestureThresholds,
        surface: Surface) -> CalibrationScore
    {
        var score = CalibrationScore(slidesCaught: 0, slides: 0, falseStarts: 0, others: 0)
        for recording in recordings {
            for sequence in touches(in: recording.frames) {
                var swipe = BottomSwipe(thresholds: thresholds, surface: surface)
                swipe.setZone(zone)
                var fired = false
                for frame in sequence + [Frame(time: (sequence.last?.time ?? 0) + 8, contacts: [])] {
                    if let verdict = swipe.feed(frame, sliding: false), verdict.rejection == nil { fired = true }
                }
                if recording.task.shouldFlick {
                    guard bottomLanding(sequence, surface: surface) != nil else { continue }
                    score.slides += 1
                    if fired { score.slidesCaught += 1 }
                } else {
                    score.others += 1
                    if fired { score.falseStarts += 1 }
                }
            }
        }
        return score
    }

    /// Where a deliberate bottom-edge flick landed, as a share of the height from the bottom; nil for anything else.
    static func bottomLanding(_ sequence: [Frame], surface: Surface) -> Double? {
        guard let first = sequence.first?.contacts.first, sequence.allSatisfy({ $0.contacts.count <= 1 }),
            !sequence.contains(where: \.buttonDown), first.y <= 0.5
        else { return nil }
        let xs = sequence.compactMap { $0.contacts.first(where: { $0.id == first.id })?.x }
        guard let low = xs.min(), let high = xs.max(), (high - low) * surface.widthMillimetres >= 5 else { return nil }
        return first.y
    }

    /// The flick zone from where the user's flicks landed: their 90th percentile and 1.5 mm, narrowed in 0.5 mm steps
    /// only while touches from the other steps would skip a track.
    static func flickZone(_ recordings: [CalibrationRecording], thresholds: GestureThresholds, surface: Surface)
        -> (zone: Double, landing: Double)?
    {
        let landings = recordings.filter { $0.task.shouldFlick }
            .flatMap { touches(in: $0.frames).compactMap { bottomLanding($0, surface: surface) } }.sorted()
        guard landings.count >= 3, let high = percentile(landings, 0.9) else { return nil }
        let range = SwipeSettings.flickZoneRange
        let step = 0.5 / surface.heightMillimetres
        var best = (zone: SwipeSettings().flickZone, rank: Int.min)
        var zone = clamp(high + 1.5 / surface.heightMillimetres, range.lowerBound, range.upperBound)
        while zone >= range.lowerBound - 1e-9 {
            let rank = rank(flickScore(recordings, zone: zone, thresholds: thresholds, surface: surface))
            // Ties go to the wider zone: as safe, and more forgiving of where the finger lands.
            if rank > best.rank { best = (zone, rank) }
            zone -= step
        }
        return (best.zone, high * surface.heightMillimetres)
    }

    /// Where a deliberate top-edge stroke landed, as a share of the height from the top; nil for anything else.
    static func landing(_ sequence: [Frame], surface: Surface) -> Double? {
        guard let first = sequence.first?.contacts.first, sequence.allSatisfy({ $0.contacts.count <= 1 }),
            !sequence.contains(where: \.buttonDown), 1 - first.y <= 0.5
        else { return nil }
        let xs = sequence.compactMap { $0.contacts.first(where: { $0.id == first.id })?.x }
        guard let low = xs.min(), let high = xs.max(), (high - low) * surface.widthMillimetres >= 8 else { return nil }
        return 1 - first.y
    }

    /// The top strip from where the user's seeks landed, never narrower than the default unless touches from the
    /// other steps (typing, taps, clicks, drags) would seek. A sideways pointer move along the top is the same
    /// movement as a seek, so it is not asked for: it only ever narrowed the strip below the user's own seeks.
    static func topBand(_ recordings: [CalibrationRecording], base: GestureThresholds, surface: Surface)
        -> (band: Double, landing: Double?)
    {
        let landings = recordings.filter { $0.task.shouldSeek }
            .flatMap { touches(in: $0.frames).compactMap { landing($0, surface: surface) } }.sorted()
        guard landings.count >= 3, let high = percentile(landings, 0.9) else { return (base.topBand, nil) }
        let step = 0.5 / surface.heightMillimetres
        let widest = clamp(
            max(high + 1.5 / surface.heightMillimetres, GestureThresholds().topBand), GestureThresholds.minimumTopBand,
            GestureThresholds.maximumTopBand)
        var best = (band: base.topBand, rank: Int.min)
        var band = widest
        while band >= GestureThresholds.minimumTopBand - 1e-9 {
            var thresholds = base
            thresholds.topBand = band
            let rank = rank(seekScore(recordings, thresholds: thresholds, surface: surface))
            // Ties go to the wider strip: as safe, and more forgiving of where the finger lands.
            if rank > best.rank { best = (band, rank) }
            band -= step
        }
        return (best.band, high * surface.heightMillimetres)
    }

    public static func analyse(_ recordings: [CalibrationRecording], surface: Surface) -> CalibrationResult {
        let defaults = GestureThresholds()
        var thresholds = defaults

        let slideSizes = recordings.filter { $0.task.shouldActivate }
            .flatMap { $0.frames.flatMap { $0.contacts.map(\.size) } }.sorted()
        let typingSizes = recordings.filter { $0.task == .typing }
            .flatMap { $0.frames.flatMap { $0.contacts.map(\.size) } }.sorted()
        let fingerSize = percentile(slideSizes, 0.98) ?? defaults.maxContactSize
        var palmSize: Double?
        if let palm = percentile(typingSizes, 0.75), palm > fingerSize {
            palmSize = palm
            thresholds.maxContactSize = clamp((fingerSize + palm) / 2, 0.9, 1.6)
        } else {
            thresholds.maxContactSize = clamp(fingerSize * 1.15, 0.9, 1.6)
        }

        // How drawn out the user's own sliding fingers get: the heel-of-hand rule starts just past them, so an
        // unusual fingertip is never taken for a palm.
        let slideShapes = recordings.filter { $0.task.shouldActivate }
            .flatMap { touches(in: $0.frames) }
            .compactMap { sequence -> Double? in
                let shapes = sequence.prefix(12).flatMap { $0.contacts.map(\.elongation) }.filter { $0 > 1 }
                return shapes.max()
            }
            .sorted()
        if slideShapes.count >= 8, let usual = percentile(slideShapes, 0.95) {
            thresholds.palmElongation = clamp(usual + 0.15, 1.5, 2.6)
        }

        let presses = recordings.filter { $0.task == .typing }.flatMap(\.keyPresses).sorted()
        let gaps = zip(presses, presses.dropFirst()).map { $1 - $0 }.filter { $0 < 3000 }.sorted()
        let typingGap = percentile(gaps, 0.98)
        if let typingGap {
            thresholds.keyQuietMilliseconds = clamp(typingGap + 120, 500, 1500)
        }

        // Keep whichever of the personal and the default thresholds scores better on this user's own touches.
        let personal = score(recordings, thresholds: thresholds, surface: surface)
        let standard = score(recordings, thresholds: defaults, surface: surface)
        let personalChosen = rank(personal) >= rank(standard)
        var chosen = personalChosen ? thresholds : defaults
        // The top strip is set on its own, from the top-edge steps, with whichever edge thresholds won.
        let top = topBand(recordings, base: chosen, surface: surface)
        chosen.topBand = top.band
        let seeks = seekScore(recordings, thresholds: chosen, surface: surface)
        let standardSeeks = seekScore(recordings, thresholds: defaults, surface: surface)
        let flicks = flickZone(recordings, thresholds: chosen, surface: surface)
        let personalFlicks = flicks.map {
            Self.flickScore(recordings, zone: $0.zone, thresholds: chosen, surface: surface)
        }
        let standardFlicks = Self.flickScore(
            recordings, zone: SwipeSettings().flickZone, thresholds: defaults, surface: surface)
        return CalibrationResult(
            thresholds: chosen, score: personalChosen ? personal : standard, defaultScore: standard,
            fingerSize: fingerSize, palmSize: palmSize, typingGap: typingGap,
            seekScore: seeks.slides > 0 ? seeks : nil, defaultSeekScore: seeks.slides > 0 ? standardSeeks : nil,
            topLanding: top.landing, flickZone: flicks?.zone, flickScore: personalFlicks,
            defaultFlickScore: flicks == nil ? nil : standardFlicks, bottomLanding: flicks?.landing)
    }

    /// False starts weigh three times a missed slide: an accidental change is worse than a slide that needs a retry.
    private static func rank(_ score: CalibrationScore) -> Int {
        score.slidesCaught - 3 * score.falseStarts
    }

    private static func travel(_ sequence: [Frame]) -> Double {
        guard let id = sequence.first?.contacts.first?.id else { return 0 }
        let ys = sequence.compactMap { $0.contacts.first(where: { $0.id == id })?.y }
        guard let low = ys.min(), let high = ys.max() else { return 0 }
        return high - low
    }

    static func percentile(_ sorted: [Double], _ p: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        return sorted[min(Int((Double(sorted.count - 1) * p).rounded()), sorted.count - 1)]
    }

    private static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        min(max(value, low), high)
    }
}
