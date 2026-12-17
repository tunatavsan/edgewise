import AppKit
import EdgewiseCore
import Synchronization

/// `Edgewise --calibration-feed=<frames.jsonl>`: runs a recording through a real `CalibrationController` without the
/// engine or a window, and prints what the calibration page would have shown. The state is throwaway (its own
/// defaults that keep nothing), haptics are counted instead of played, and the recording is saved to a temporary
/// folder. Frames go in on a background queue at ten times their recorded pace, as the engine would feed them.
@MainActor enum CalibrationFeed {
    nonisolated static let pace = 10.0

    static func run(path: String) {
        let recording: Recording
        do {
            recording = try Recording.read(contentsOf: path)
        } catch {
            print("Cannot read \(path)")
            exit(1)
        }
        let device = recording.primaryDevice
        let surface = device?.surface ?? .macBookPro14
        let frames = recording.frames.filter { $0.family == (device?.family ?? $0.family) }.map(\.frame)
        let span = ((frames.last?.time ?? 0) - (frames.first?.time ?? 0)) / 1000
        print(
            "Feeding \(frames.count) frames (\(String(format: "%.1f", span)) s) at \(Int(pace))× pace, pad "
                + "\(Format.size(surface))\(device == nil ? " (no device line: assumed)" : "")")

        let defaults = ScratchDefaults(suiteName: "com.tavsan.edgewise.calibration-feed")
        let state = AppState(defaults: defaults ?? ScratchDefaults())
        state.health.trackpad = TrackpadInfo(
            name: "Recorded trackpad", surface: surface, multitouchID: 0, isBuiltIn: device?.builtIn ?? true)
        let haptics = CountingHaptics()
        let controller = CalibrationController(state: state, haptics: haptics, window: { nil })
        controller.idleClock = false
        controller.recordingsFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("edgewise-calibration-feed", isDirectory: true)
        var lastLine = ""
        var lastAttempts: [Int: Int] = [:]
        controller.onPhase = { phase in
            if case .running(let progress) = phase { lastAttempts[progress.index] = progress.attempts.count }
            let line = describe(phase, detailed: false)
            guard line != lastLine else { return }
            lastLine = line
            print(describe(phase, detailed: true))
        }

        controller.handle(.start)
        let feeder = Feeder()
        DispatchQueue(label: "edgewise.calibration-feed", qos: .userInteractive).async {
            let start = ProcessInfo.processInfo.systemUptime
            let first = frames.first?.time ?? 0
            for frame in frames {
                // As the engine does: frames go to calibration only while it runs.
                guard controller.isRunning else { break }
                let wait = start + (frame.time - first) / 1000 / pace - ProcessInfo.processInfo.systemUptime
                if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                controller.feed(frame)
                feeder.fed.add(1, ordering: .relaxed)
            }
            feeder.done.store(true, ordering: .releasing)
        }

        // The controller publishes on the main queue: keep it turning until the feed is over and the phase settled.
        let deadline = Date().addingTimeInterval(span / pace + 30)
        while Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            guard feeder.done.load(ordering: .acquiring) else { continue }
            if case .analysing = state.calibration { continue }
            break
        }
        // The recording is written on a queue of its own: leaving before it lands would lose it.
        controller.waitForSaves(seconds: 10)
        print("Fed \(feeder.fed.load(ordering: .relaxed)) of \(frames.count) frames")
        let total = lastAttempts.values.reduce(0, +)
        let perStep = lastAttempts.sorted { $0.key < $1.key }.map { "\($0.value)" }.joined(separator: " ")
        // The published progress keeps only the last `attemptsShown` attempts of a step, so these are lower bounds; the
        // haptics below count every attempt (one each).
        print("Attempts shown (last \(CalibrationController.attemptsShown) per step): \(total) (per step: \(perStep))")
        print("Haptics: \(haptics.summary)")
        print("Final: \(describe(state.calibration, detailed: true))")
    }

    private static func describe(_ phase: CalibrationPhase, detailed: Bool) -> String {
        switch phase {
        case .idle:
            return "idle"
        case .running(let progress):
            let attempts = progress.attempts
            let hits = attempts.filter { $0.outcome == .hit }.count
            let mistakes = attempts.filter { if case .falseTrigger = $0.outcome { true } else { false } }.count
            var line = "running · step \(progress.index + 1)/\(progress.steps.count) \(progress.step.rawValue) · "
                + "attempts \(attempts.count) (\(hits) hit, \(attempts.count - hits - mistakes) missed, \(mistakes) mistakes)"
            guard detailed else { return line }
            if let target = progress.target {
                line += " · target \(progress.targetIndex + 1)/\(progress.targetCount) \(target)"
            } else if progress.step.isPositive {
                line += " · step done"
            }
            if let seconds = progress.secondsLeft { line += " · \(String(format: "%.1f", seconds)) s left" }
            return line
        case .analysing:
            return "analysing"
        case .result(let result):
            var line = "result · improves: \(result.improves ? "yes" : "no") · \(result.rows.count) rows, "
                + "\(result.changes.count) changes"
            guard detailed else { return line }
            for row in result.rows {
                let counts =
                    row.isNegative
                    ? "\(row.before) → \(row.after) mistakes" : "\(row.before)/\(row.total) → \(row.after)/\(row.total)"
                line += "\n  \(row.title): \(counts)"
            }
            for change in result.changes { line += "\n  \(change.name): \(change.before) → \(change.after)" }
            if !result.everydayUseMeasured { line += "\n  everyday use was not measured: nothing was widened" }
            return line
        case .failed(let message):
            return "failed: \(message)"
        }
    }
}

/// What the feeding queue tells the main thread.
private final class Feeder: Sendable {
    let fed = Atomic<Int>(0)
    let done = Atomic<Bool>(false)
}

/// Defaults that read nothing and keep nothing: settings changed in a check or a snapshot never reach the disk.
final class ScratchDefaults: UserDefaults, @unchecked Sendable {
    override func set(_ value: Any?, forKey defaultName: String) {}
    override func data(forKey defaultName: String) -> Data? { nil }
}

/// Haptics that are counted, not played.
final class CountingHaptics: HapticOutput, @unchecked Sendable {
    private let counts = Mutex<[String: Int]>([:])

    func play(_ haptic: Haptic) { counts.withLock { $0["\(haptic)", default: 0] += 1 } }
    func configure(_ feedback: FeedbackSettings) {}

    var summary: String {
        let counts = counts.withLock { $0 }
        guard !counts.isEmpty else { return "none" }
        return counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
    }
}
