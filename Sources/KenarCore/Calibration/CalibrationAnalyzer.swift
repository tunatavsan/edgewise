import Foundation

/// A recording replayed through the pipeline under one set of settings: how every attempt came out.
struct CalibrationEvaluation {
    struct StepResult {
        var groups: [AttemptGroup] = []
        var targets: [CalibrationTarget] = []
        /// One per group: the target counted for it, and whether the settings recognised it.
        var hits: [Bool] = []
        /// Gestures that fired in this step without being an attempt's target.
        var falseFires: [CalibrationTarget] = []
        /// How long after a key press each false trigger's touch landed (infinite when no key was pressed).
        var falseGaps: [Double] = []
        var ran = false

        var hitCount: Int { hits.filter { $0 }.count }
    }

    var steps: [CalibrationStep: StepResult] = [:]
    var hits: Int { steps.values.reduce(0) { $0 + $1.hitCount } }
    var falseTriggers: Int { steps.values.reduce(0) { $0 + $1.falseFires.count } }
    /// Hits minus three times the false triggers: a mistake costs more than a recognised gesture earns.
    var score: Int { hits - CalibrationAnalyzer.falseWeight * falseTriggers }

    func target(step: CalibrationStep, group index: Int) -> CalibrationTarget? {
        guard let result = steps[step], !result.targets.isEmpty else { return nil }
        return result.targets[min(index, result.targets.count - 1)]
    }
}

/// The settings the analysis may change, each with how it narrows and what it needs as evidence.
enum CalibrationKnob: CaseIterable {
    case band, maxContactSize, palmElongation, stripHeight, flickZone, topBand, cornerSize

    func value(_ settings: Settings) -> Double {
        switch self {
        case .band: settings.thresholds.band
        case .maxContactSize: settings.thresholds.maxContactSize
        case .palmElongation: settings.thresholds.palmElongation
        case .stripHeight: settings.bottom.stripHeight
        case .flickZone: settings.bottom.flickZone
        case .topBand: settings.top.band
        case .cornerSize: settings.corners.sizeMillimetres
        }
    }

    func set(_ value: Double, in settings: inout Settings) {
        switch self {
        case .band: settings.thresholds.band = value
        case .maxContactSize: settings.thresholds.maxContactSize = value
        case .palmElongation: settings.thresholds.palmElongation = value
        case .stripHeight: settings.bottom.stripHeight = value
        case .flickZone: settings.bottom.flickZone = value
        case .topBand: settings.top.band = value
        case .cornerSize: settings.corners.sizeMillimetres = value
        }
    }

    /// One narrowing step: half a millimetre where the value is a distance, else its natural step.
    func narrowStep(_ surface: Surface) -> Double {
        switch self {
        case .band: 0.5 / surface.widthMillimetres
        case .maxContactSize, .palmElongation: 0.05
        case .stripHeight, .flickZone, .topBand: 0.5 / surface.heightMillimetres
        case .cornerSize: 0.5
        }
    }

    /// The narrowest value the search goes to.
    var floor: Double {
        switch self {
        case .band: 0.03
        case .maxContactSize: GestureThresholds().maxContactSize
        case .palmElongation: 1.5
        case .stripHeight: BottomSettings.stripHeightRange.lowerBound
        case .flickZone: BottomSettings.flickZoneRange.lowerBound
        case .topBand: TopSettings.bandRange.lowerBound
        case .cornerSize: CornerSettings.sizeRange.lowerBound
        }
    }

    /// The kinds of false trigger this value can cause.
    var causes: Set<CalibrationAnalyzer.Kind> {
        switch self {
        case .band, .palmElongation: [.edge]
        case .maxContactSize: [.edge, .tap, .corner]
        case .stripHeight: [.tap]
        case .flickZone: [.flick]
        case .topBand: [.scrub]
        case .cornerSize: [.corner]
        }
    }

    /// The steps whose attempts say anything about this value.
    var evidence: [CalibrationStep] {
        switch self {
        case .band: [.rightEdge, .leftEdge]
        case .maxContactSize, .palmElongation: [.rightEdge, .leftEdge, .bottomTaps, .bottomFlicks, .topScrub, .cornerTaps]
        case .stripHeight: [.bottomTaps]
        case .flickZone: [.bottomFlicks]
        case .topBand: [.topScrub]
        case .cornerSize: [.cornerTaps]
        }
    }
}

struct CalibrationAnalyzer {
    static let falseWeight = 3

    enum Kind: Hashable { case edge, tap, flick, scrub, corner }

    let recording: Recording
    let current: Settings

    private var surface: Surface { recording.primaryDevice?.surface ?? .macBookPro14 }

    /// The frames of the primary device with their labels, once.
    private var frames: [(frame: Frame, label: String)] {
        let family = recording.primaryDevice?.family ?? 109
        return recording.frames.filter { $0.family == family }.map { ($0.frame, $0.step) }
    }

    func run() -> CalibrationResult {
        let labelled = frames
        let evaluate = { (settings: Settings) in evaluation(of: settings, frames: labelled) }
        let base = evaluate(current)
        guard !base.steps.isEmpty else {
            return CalibrationResult(proposed: current, rows: [], changes: [], improves: false)
        }

        var best = (settings: current, evaluation: base)
        var candidate = candidateSettings(from: base)
        if candidate != current {
            var candidateEvaluation = evaluate(candidate)
            search(&candidate, &candidateEvaluation, evaluate: evaluate)
            if candidateEvaluation.score > best.evaluation.score { best = (candidate, candidateEvaluation) }
        }
        let defaults = defaultSettings(applyingTo: current, evidence: base)
        if defaults != current && defaults != candidate {
            let defaultsEvaluation = evaluate(defaults)
            if defaultsEvaluation.score > best.evaluation.score { best = (defaults, defaultsEvaluation) }
        }

        return CalibrationResult(
            proposed: best.settings, rows: rows(before: base, after: best.evaluation),
            changes: changes(from: current, to: best.settings), improves: best.evaluation.score > base.score)
    }

    // MARK: Replay

    func evaluation(of settings: Settings, frames: [(frame: Frame, label: String)]) -> CalibrationEvaluation {
        var observation = TouchObservation(settings: settings, surface: surface, skipsIdleFrames: true)
        var groupers: [CalibrationStep: AttemptGrouper] = [:]
        var result = CalibrationEvaluation()
        var fires: [CalibrationStep: [ObservedFire]] = [:]
        var groups: [CalibrationStep: [AttemptGroup]] = [:]
        for step in CalibrationStep.allCases {
            groupers[step] = AttemptGrouper(step: step, surface: surface)
        }
        for (frame, label) in frames {
            if let step = CalibrationStep(rawValue: label) { result.steps[step, default: .init()].ran = true }
            let seen = observation.feed(frame, label: label)
            for fire in seen.fires {
                if let step = CalibrationStep(rawValue: fire.label) { fires[step, default: []].append(fire) }
            }
            for touch in seen.done where !touch.crossed {
                guard let step = CalibrationStep(rawValue: touch.stepLabel), step.isPositive else { continue }
                groups[step, default: []] += groupers[step]?.add(touch) ?? []
            }
        }
        for step in CalibrationStep.allCases where step.isPositive {
            groups[step, default: []] += groupers[step]?.flush(now: .infinity) ?? []
        }

        for step in CalibrationStep.allCases {
            guard var stepResult = result.steps[step] else { continue }
            var stepFires = fires[step] ?? []
            if step.isPositive {
                stepResult.groups = groups[step] ?? []
                stepResult.targets = step.targets(for: current)
                for (index, group) in stepResult.groups.enumerated() {
                    let target = stepResult.targets[min(index, stepResult.targets.count - 1)]
                    let hit = group.fired.contains(target)
                    stepResult.hits.append(hit)
                    if hit, let position = stepFires.firstIndex(where: { $0.gesture == target }) {
                        stepFires.remove(at: position)
                    }
                }
            }
            stepResult.falseFires = stepFires.map(\.gesture)
            stepResult.falseGaps = stepFires.map(\.sinceKeyAtDown)
            result.steps[step] = stepResult
        }
        return result
    }

    // MARK: Candidate

    /// Nearest-rank percentile of `values` (0...1).
    static func percentile(_ values: [Double], _ fraction: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let rank = Int((fraction * Double(sorted.count)).rounded(.up))
        return sorted[min(sorted.count - 1, max(0, rank - 1))]
    }

    private func clamp(_ value: Double, _ range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }

    /// Rounds a distance to a tenth of a millimetre, so the proposal reads cleanly.
    private func tenth(_ millimetres: Double) -> Double { (millimetres * 10).rounded() / 10 }

    func candidateSettings(from evaluation: CalibrationEvaluation) -> Settings {
        var settings = current
        let width = surface.widthMillimetres
        let height = surface.heightMillimetres
        let minimumSamples = 2

        func touches(_ step: CalibrationStep) -> [ObservedTouch] {
            (evaluation.steps[step]?.groups ?? []).flatMap(\.touches)
        }

        // Side band: where the slides landed, counted from their own edge.
        var landings: [Double] = []
        for (step, side) in [(CalibrationStep.rightEdge, Edge.right), (.leftEdge, .left)] {
            let deliberate = touches(step).filter { $0.verticalMillimetres(surface) >= 3 }
            let pool = deliberate.count >= 3 ? deliberate : []
            landings += pool.map { (side == .right ? 1 - $0.startX : $0.startX) * width }
        }
        if landings.count >= 3, let edge = Self.percentile(landings, 0.95) {
            settings.thresholds.band = clamp(tenth(edge + 1.5) / width, 0.03...0.2)
        }

        // Contact size and palm shape of the hand's deliberate touches.
        var deliberate: [ObservedTouch] = []
        for step in CalibrationStep.allCases where step.isPositive { deliberate += touches(step) }
        if deliberate.count >= minimumSamples {
            if let size = Self.percentile(deliberate.map(\.maxSize), 0.95) {
                settings.thresholds.maxContactSize = clamp(
                    max(size + 0.15, GestureThresholds().maxContactSize), 0.5...3)
            }
            if let elongation = Self.percentile(deliberate.map(\.maxElongation), 0.95) {
                settings.thresholds.palmElongation = clamp(elongation + 0.15, 1.5...2.6)
            }
        }

        let taps = evaluation.steps[.bottomTaps].map { result in
            result.groups.enumerated().map { (index, group) in
                (zone: evaluation.target(step: .bottomTaps, group: index), touch: group.touches[0])
            }
        } ?? []
        if taps.count >= minimumSamples, let top = Self.percentile(taps.map { $0.touch.startY * height }, 0.9) {
            settings.bottom.stripHeight = clamp(tenth(top + 1.5) / height, BottomSettings.stripHeightRange)
        }
        // Middle zone: halfway between the middle taps' furthest and the side taps' nearest distance from the centre.
        let middle = taps.filter { $0.zone == .bottomTap(.middle) }.map { abs($0.touch.startX - 0.5) }
        let sides = taps.filter { $0.zone != .bottomTap(.middle) }.map { abs($0.touch.startX - 0.5) }
        if let reach = middle.max(), let nearest = sides.min(), reach < nearest {
            settings.bottom.middleWidth = clamp(reach + nearest, BottomSettings.middleWidthRange)
        }

        let flicks = touches(.bottomFlicks)
        if flicks.count >= minimumSamples, let top = Self.percentile(flicks.map { $0.startY * height }, 0.9) {
            settings.bottom.flickZone = clamp(tenth(top + 1.5) / height, BottomSettings.flickZoneRange)
        }

        let scrubs = touches(.topScrub)
        if scrubs.count >= minimumSamples,
            let down = Self.percentile(scrubs.map { (1 - $0.startY) * height }, 0.9)
        {
            settings.top.band = clamp(tenth(down + 1.5) / height, TopSettings.bandRange)
        }

        let corners = touches(.cornerTaps)
        if corners.count >= minimumSamples,
            let reach = Self.percentile(
                corners.map { max((1 - $0.startY) * height, min($0.startX, 1 - $0.startX) * width) }, 0.9)
        {
            settings.corners.sizeMillimetres = clamp(tenth(reach + 1.5), CornerSettings.sizeRange)
        }

        if let quiet = keyQuiet(from: evaluation) { settings.thresholds.keyQuietMilliseconds = quiet }
        return settings
    }

    /// The typing step's false triggers started a given time after a key; a quiet time just past the latest of them
    /// would have stopped them, as long as it stays under the shortest gap at which a deliberate attempt was made.
    private func keyQuiet(from evaluation: CalibrationEvaluation) -> Double? {
        guard let typing = evaluation.steps[.typing], typing.ran else { return nil }
        let gaps = typing.falseGaps.filter(\.isFinite)
        guard let latest = gaps.max() else { return nil }
        var quiet = latest + 50
        let deliberate = CalibrationStep.allCases.filter(\.isPositive).flatMap { step in
            (evaluation.steps[step]?.groups ?? []).flatMap(\.touches).map(\.sinceKeyAtDown)
        }.filter(\.isFinite)
        if let shortest = deliberate.min() { quiet = min(quiet, shortest - 1) }
        guard quiet > current.thresholds.keyQuietMilliseconds else { return nil }
        return min(quiet.rounded(), 3000)
    }

    /// The current settings with the measured values put back to the defaults, where this recording measured them.
    func defaultSettings(applyingTo settings: Settings, evidence: CalibrationEvaluation) -> Settings {
        var result = settings
        let standard = Settings()
        for knob in CalibrationKnob.allCases where knob.evidence.contains(where: { evidence.steps[$0]?.ran == true }) {
            knob.set(knob.value(standard), in: &result)
        }
        if evidence.steps[.bottomTaps]?.ran == true { result.bottom.middleWidth = standard.bottom.middleWidth }
        if evidence.steps[.typing]?.ran == true {
            result.thresholds.keyQuietMilliseconds = standard.thresholds.keyQuietMilliseconds
        }
        return result
    }

    // MARK: Search

    /// Narrows each changed value that can cause the false triggers the candidate still has, while the score improves.
    private func search(
        _ candidate: inout Settings, _ evaluation: inout CalibrationEvaluation,
        evaluate: (Settings) -> CalibrationEvaluation
    ) {
        for knob in CalibrationKnob.allCases where knob.value(candidate) != knob.value(current) {
            let falseKinds = Set(evaluation.steps.values.flatMap(\.falseFires).map(Self.kind(of:)))
            guard !knob.causes.isDisjoint(with: falseKinds) else { continue }
            for _ in 0..<40 {
                let narrower = knob.value(candidate) - knob.narrowStep(surface)
                guard narrower >= knob.floor - 1e-9 else { break }
                var trial = candidate
                knob.set(narrower, in: &trial)
                let trialEvaluation = evaluate(trial)
                guard trialEvaluation.score > evaluation.score else { break }
                candidate = trial
                evaluation = trialEvaluation
            }
        }
    }

    static func kind(of gesture: CalibrationTarget) -> Kind {
        switch gesture {
        case .edgeSlide: .edge
        case .bottomTap: .tap
        case .bottomFlick: .flick
        case .topScrub: .scrub
        case .cornerDoubleTap: .corner
        }
    }

    // MARK: Result

    private func rows(before: CalibrationEvaluation, after: CalibrationEvaluation) -> [CalibrationRow] {
        var rows: [CalibrationRow] = []
        for step in CalibrationStep.allCases {
            guard let was = before.steps[step], was.ran, let now = after.steps[step] else { continue }
            if step.isPositive {
                rows.append(
                    CalibrationRow(
                        title: Self.rowTitle(step), before: was.hitCount, after: now.hitCount, total: was.groups.count,
                        isNegative: false))
            } else {
                rows.append(
                    CalibrationRow(
                        title: Self.rowTitle(step), before: was.falseFires.count, after: now.falseFires.count, total: 0,
                        isNegative: true))
            }
        }
        return rows
    }

    static func rowTitle(_ step: CalibrationStep) -> String {
        switch step {
        case .rightEdge: "Right edge slides"
        case .leftEdge: "Left edge slides"
        case .bottomTaps: "Bottom taps"
        case .bottomFlicks: "Bottom flicks"
        case .topScrub: "Top edge slides"
        case .cornerTaps: "Corner double taps"
        case .pointer: "Mistakes during everyday use"
        case .typing: "Mistakes while typing"
        }
    }

    private func changes(from old: Settings, to new: Settings) -> [CalibrationChange] {
        let width = surface.widthMillimetres
        let height = surface.heightMillimetres
        func millimetres(_ value: Double) -> String { String(format: "%.1f mm", value) }
        func plain(_ value: Double) -> String { String(format: "%.2f", value) }
        var changes: [CalibrationChange] = []
        func add(_ name: String, _ before: Double, _ after: Double, _ format: (Double) -> String) {
            if before != after { changes.append(CalibrationChange(name: name, before: format(before), after: format(after))) }
        }
        add("Edge band", old.thresholds.band * width, new.thresholds.band * width, millimetres)
        add("Largest finger size", old.thresholds.maxContactSize, new.thresholds.maxContactSize, plain)
        add("Palm shape limit", old.thresholds.palmElongation, new.thresholds.palmElongation, plain)
        add("Bottom strip height", old.bottom.stripHeight * height, new.bottom.stripHeight * height, millimetres)
        add("Middle tap zone width", old.bottom.middleWidth * width, new.bottom.middleWidth * width, millimetres)
        add("Flick zone height", old.bottom.flickZone * height, new.bottom.flickZone * height, millimetres)
        add("Top edge band", old.top.band * height, new.top.band * height, millimetres)
        add("Corner size", old.corners.sizeMillimetres, new.corners.sizeMillimetres, millimetres)
        add(
            "Quiet time after typing", old.thresholds.keyQuietMilliseconds, new.thresholds.keyQuietMilliseconds,
            { String(format: "%.0f ms", $0) })
        return changes
    }
}
