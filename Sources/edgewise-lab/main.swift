import Foundation
import EdgewiseCore

// edgewise-lab: developer tool. `edgewise-lab replay [--json] <frames.jsonl>...` feeds recorded sessions through the gesture
// pipeline and reports, per recording step, what fired.

/// What the recorder asked the user to do in a step, for scoring edge slides. Steps not listed are not scored.
let slideTasks: [String: Bool] = [
    // true: deliberate slides that should activate; false: touches that should not start one.
    "right-strokes": true, "right-slow": true, "right-fast": true, "left-strokes": true, "left": true, "fine": true,
    "tap": false, "click": false, "drag": false, "typing": false, "two-finger": false, "thumb": false,
    "pointer-edge": false, "hold-right": false, "hold-left": false,
]

struct StepReport: Codable {
    var step: String
    var files: Int = 0
    var frames: Int = 0
    /// nil when the step is not a slide or non-slide task.
    var slides: Int?
    var slidesCaught: Int?
    var falseStarts: Int?
    var others: Int?
    var bottomTaps = 0
    var bottomFlicks = 0
    var scrubsArmed = 0
    var scrubs = 0
    var cornerDoubleTaps = 0
    var verdicts = 0
}

struct FileReport: Codable {
    var file: String
    var steps: [StepReport]
    var totals: StepReport
}

struct Report: Codable {
    var recordings: [FileReport]
    var totals: StepReport
}

/// Splits frames into single touch-down-to-lift-off sequences.
func touches(in frames: [Frame]) -> [[Frame]] {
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

func travel(_ sequence: [Frame]) -> Double {
    guard let id = sequence.first?.contacts.first?.id else { return 0 }
    let ys = sequence.compactMap { $0.contacts.first(where: { $0.id == id })?.y }
    guard let low = ys.min(), let high = ys.max() else { return 0 }
    return high - low
}

/// v1's `--replay` scoring: each touch alone through a fresh pipeline; a slide counts when it began and was not undone.
func scoreSlides(_ frames: [Frame], shouldSlide: Bool, surface: Surface, into report: inout StepReport) {
    let thresholds = GestureThresholds()
    for sequence in touches(in: frames) {
        let startsOnEdge =
            sequence.first?.contacts.first.map { $0.x < thresholds.band || $0.x > 1 - thresholds.band } ?? false
        var pipeline = GesturePipeline(configuration: GestureConfiguration(), surface: surface)
        var activated = false
        var reverted = false
        for frame in sequence {
            for event in pipeline.feed(frame) {
                if case .edge(.began) = event { activated = true }
                if case .edge(.cancelled(_, true)) = event { reverted = true }
            }
        }
        let counted = activated && !reverted
        if shouldSlide {
            guard startsOnEdge, travel(sequence) * surface.heightMillimetres >= 1.0 else { continue }
            report.slides = (report.slides ?? 0) + 1
            if counted { report.slidesCaught = (report.slidesCaught ?? 0) + 1 }
        } else {
            report.others = (report.others ?? 0) + 1
            if counted { report.falseStarts = (report.falseStarts ?? 0) + 1 }
        }
    }
}

func add(_ total: inout StepReport, _ part: StepReport) {
    func sum(_ a: Int?, _ b: Int?) -> Int? { a == nil && b == nil ? nil : (a ?? 0) + (b ?? 0) }
    total.frames += part.frames
    total.slides = sum(total.slides, part.slides)
    total.slidesCaught = sum(total.slidesCaught, part.slidesCaught)
    total.falseStarts = sum(total.falseStarts, part.falseStarts)
    total.others = sum(total.others, part.others)
    total.bottomTaps += part.bottomTaps
    total.bottomFlicks += part.bottomFlicks
    total.scrubsArmed += part.scrubsArmed
    total.scrubs += part.scrubs
    total.cornerDoubleTaps += part.cornerDoubleTaps
    total.verdicts += part.verdicts
}

func replay(path: String) -> FileReport? {
    guard let recording = try? Recording.read(contentsOf: path) else {
        FileHandle.standardError.write(Data("cannot read \(path)\n".utf8))
        return nil
    }
    let surface = recording.primaryDevice?.surface ?? .macBookPro14
    var byStep: [String: StepReport] = [:]
    for step in recording.steps() {
        var part = StepReport(step: step.name)
        let frames = step.frames.map(\.frame)
        part.frames = frames.count
        // The whole step through one pipeline, as the app would see it.
        var pipeline = GesturePipeline(configuration: GestureConfiguration(), surface: surface)
        for frame in frames {
            for event in pipeline.feed(frame) {
                switch event {
                case .bottomTap: part.bottomTaps += 1
                case .bottomFlick: part.bottomFlicks += 1
                case .scrub(.armed): part.scrubsArmed += 1
                case .scrub(.began): part.scrubs += 1
                case .cornerDoubleTap: part.cornerDoubleTaps += 1
                default: break
                }
            }
        }
        _ = pipeline.reset()
        part.verdicts = pipeline.drainVerdicts().count
        if let shouldSlide = slideTasks[step.name] {
            scoreSlides(frames, shouldSlide: shouldSlide, surface: surface, into: &part)
        }
        add(&byStep[step.name, default: StepReport(step: step.name)], part)
    }
    var total = StepReport(step: "total")
    let steps = byStep.keys.sorted().compactMap { byStep[$0] }
    for step in steps { add(&total, step) }
    return FileReport(file: path, steps: steps, totals: total)
}

func slideText(_ step: StepReport) -> String {
    var parts: [String] = []
    if let slides = step.slides { parts.append("slides \(step.slidesCaught ?? 0)/\(slides)") }
    if let others = step.others { parts.append("false starts \(step.falseStarts ?? 0)/\(others)") }
    return parts.isEmpty ? "not scored" : parts.joined(separator: ", ")
}

func printText(_ report: Report) {
    func line(_ step: StepReport) -> String {
        "\(slideText(step)) · bottom taps \(step.bottomTaps) · flicks \(step.bottomFlicks) · "
            + "scrubs \(step.scrubs) (armed \(step.scrubsArmed)) · corner double taps \(step.cornerDoubleTaps)"
    }
    for file in report.recordings {
        print("== \(file.file)")
        for step in file.steps { print("\(step.step.padding(toLength: 15, withPad: " ", startingAt: 0)) \(line(step))") }
        print("total: \(line(file.totals))")
    }
    if report.recordings.count > 1 { print("all recordings: \(line(report.totals))") }
}

/// The v1 probe recordings' step names as calibration steps; steps not listed are left out of the analysis.
let v1Steps: [String: CalibrationStep] = [
    "left": .leftEdge, "left-strokes": .leftEdge,
    "right-fast": .rightEdge, "right-slow": .rightEdge, "right-strokes": .rightEdge, "fine": .rightEdge,
    "typing": .typing,
    "click": .pointer, "drag": .pointer, "tap": .pointer, "thumb": .pointer, "two-finger": .pointer,
    "hold-left": .pointer, "hold-right": .pointer, "pointer-edge": .pointer,
]

func calibrate(_ arguments: [String]) -> Int32 {
    var path: String?
    var settingsPath: String?
    var mapV1 = false
    var remaining = arguments[...]
    while let argument = remaining.popFirst() {
        switch argument {
        case "--map-v1": mapV1 = true
        case "--settings": settingsPath = remaining.popFirst()
        default: path = argument
        }
    }
    guard let path, var recording = try? Recording.read(contentsOf: path) else {
        print("usage: edgewise-lab calibrate <frames.jsonl> [--map-v1] [--settings <settings.json>]")
        return 2
    }
    // What the session ran under, when the recording says; else the defaults. `--settings` overrides both.
    var settings = recording.calibrationSettings ?? Settings()
    if let settingsPath {
        guard let data = FileManager.default.contents(atPath: settingsPath) else {
            print("cannot read \(settingsPath)")
            return 2
        }
        settings = Settings.decode(data)
    }
    if mapV1 {
        recording.frames = recording.frames.map { recorded in
            var frame = recorded
            frame.step = v1Steps[recorded.step.split(separator: "#").first.map(String.init) ?? recorded.step]?.rawValue
                ?? "ignored"
            return frame
        }
    }
    let start = Date()
    let result = CalibrationAnalysis.analyze(recording, current: settings)
    let seconds = Date().timeIntervalSince(start)
    for row in result.rows {
        let total = row.isNegative ? "" : " of \(row.total)"
        print("\(row.title.padding(toLength: 32, withPad: " ", startingAt: 0)) \(row.before)\(total) -> \(row.after)")
    }
    for change in result.changes { print("change: \(change.name) \(change.before) -> \(change.after)") }
    if !result.everydayUseMeasured { print("everyday use was not measured: nothing was widened") }
    print("improves: \(result.improves)")
    print(String(format: "analysis took %.3f s", seconds))
    return 0
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "calibrate" { exit(calibrate(Array(arguments.dropFirst()))) }
guard arguments.first == "replay" else {
    print("usage: edgewise-lab replay [--json] <frames.jsonl>... | calibrate <frames.jsonl> [--map-v1]")
    exit(arguments.isEmpty ? 0 : 2)
}
let json = arguments.contains("--json")
let paths = arguments.dropFirst().filter { $0 != "--json" }
// A calibration recording is analysed, not scored step by step: say so instead of printing "not scored" per step.
var replayable: [String] = []
for path in paths {
    if let recording = try? Recording.read(contentsOf: path), recording.isCalibration {
        print("\(path): this is a calibration recording, which replay does not score. Use: edgewise-lab calibrate \(path)")
    } else {
        replayable.append(path)
    }
}
if !paths.isEmpty && replayable.isEmpty { exit(0) }
let files = replayable.compactMap(replay(path:))
guard !paths.isEmpty, files.count == replayable.count else {
    print("usage: edgewise-lab replay [--json] <frames.jsonl>...")
    exit(2)
}
var grand = StepReport(step: "total")
for file in files { add(&grand, file.totals) }
let report = Report(recordings: files, totals: grand)
if json {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? encoder.encode(report), let text = String(data: data, encoding: .utf8) { print(text) }
} else {
    printText(report)
}
