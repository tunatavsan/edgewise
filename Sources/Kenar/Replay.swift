import Foundation
import KenarCore

/// Replays a recorded probe session (`frames.jsonl`) through the slide detector and prints how each step scores.
/// `Kenar --replay=<frames.jsonl>`; a development check that the Swift detector matches the recorded analysis.
enum Replay {
    static let tasks: [String: CalibrationTask] = [
        "right-strokes": .slideRight, "right-slow": .slideRight, "right-fast": .slideRight,
        "left-strokes": .slideLeft, "left": .slideLeft, "fine": .fine, "tap": .tap, "click": .click,
        "drag": .drag, "typing": .typing, "two-finger": .twoFinger, "thumb": .typing, "pointer-edge": .tap,
        "hold-right": .tap, "hold-left": .tap,
    ]

    /// Peeks (`touched`) that were not followed by a slide from the same rest: the level shown to a resting touch.
    static func peeks(_ frames: [Frame], surface: Surface) -> Int {
        var recognizer = EdgeRecognizer(thresholds: GestureThresholds(), surface: surface)
        var count = 0
        var pending = false
        for frame in frames {
            for event in recognizer.feed(frame) {
                switch event {
                case .touched: pending = true
                case .began: pending = false
                case .released:
                    if pending { count += 1 }
                    pending = false
                default: break
                }
            }
        }
        return count + (pending ? 1 : 0)
    }

    /// Bottom-edge flicks the swipe rule fires on. No recorded step asks for one, so every fire is a false one.
    static func flicks(_ frames: [Frame], surface: Surface, band: Double? = nil) -> (fired: Int, judged: Int) {
        var recognizer = EdgeRecognizer(thresholds: GestureThresholds(), surface: surface)
        var swipe = BottomSwipe(thresholds: GestureThresholds(), surface: surface)
        if let band {
            swipe.ceiling += band - swipe.startBand
            swipe.startBand = band
        }
        var fired = 0
        var judged = 0
        for frame in frames {
            _ = recognizer.feed(frame)
            guard let verdict = swipe.feed(frame, sliding: recognizer.isActive) else { continue }
            judged += 1
            if verdict.rejection == nil { fired += 1 }
        }
        return (fired, judged)
    }

    /// Top-edge seeks the seek rule starts. No recorded step asks for one, so every start is a false one.
    static func seeks(_ frames: [Frame], surface: Surface, band: Double? = nil)
        -> (started: Int, applied: Int, passed: Int)
    {
        var thresholds = GestureThresholds()
        if let band { thresholds.topBand = band }
        var recognizer = EdgeRecognizer(thresholds: GestureThresholds(), surface: surface)
        var seek = TopSeek(thresholds: thresholds, surface: surface)
        var started = 0
        var applied = 0
        var passed = 0
        for frame in frames {
            _ = recognizer.feed(frame)
            for event in seek.feed(frame, sliding: recognizer.isActive) {
                if event == .began { started += 1 }
                if case .ended = event { applied += 1 }
                if case .passed = event { passed += 1 }
            }
        }
        return (started, applied, passed)
    }

    static func run(_ path: String) {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            print("cannot read \(path)")
            return
        }
        var byStep: [String: [Frame]] = [:]
        for line in text.split(separator: "\n") {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                object["dev"] as? Int == 109, let step = object["step"] as? String, let stamp = object["ts"] as? Double,
                let raw = object["c"] as? [[Double]]
            else { continue }
            // A short or malformed row is skipped rather than trusted.
            let contacts = raw.filter { $0.count >= 7 && Int(exactly: $0[1]).map { (3...6).contains($0) } == true }
                .filter { Int(exactly: $0[0]) != nil }
                .map {
                    Contact(
                        id: Int($0[0]), x: $0[2], y: $0[3], size: $0[6],
                        fingerID: $0.count > 12 ? Int(exactly: $0[12]) ?? 0 : 0,
                        elongation: $0.count > 8 && $0[8] > 0 ? $0[7] / $0[8] : 1)
                }
            let frame = Frame(
                time: stamp * 1000, contacts: contacts, buttonDown: (object["btn"] as? Int ?? 0) != 0,
                sinceKeyPress: object["key"] as? Double ?? .infinity)
            byStep[String(step.split(separator: "#")[0]), default: []].append(frame)
        }
        let surface = Surface.macBookPro14
        var total: [CalibrationRecording] = []
        var peekTotals: [String: Int] = [:]
        var flickTotals = (fired: 0, judged: 0)
        var seekTotals = (started: 0, passed: 0)
        for frames in byStep.values {
            let counted = flicks(frames, surface: surface)
            flickTotals = (flickTotals.fired + counted.fired, flickTotals.judged + counted.judged)
            let seeking = seeks(frames, surface: surface)
            seekTotals = (seekTotals.started + seeking.started, seekTotals.passed + seeking.passed)
        }
        // Seeks that would have been applied at a few strip widths: none of these steps is a seek, so any is false.
        let widths = [0.075, 0.10, 0.13, 0.16, 0.20, 0.23, 0.26, 0.30, 0.34].map { band -> String in
            let applied = byStep.values.reduce(0) { $0 + seeks($1, surface: surface, band: band).applied }
            return "\(String(format: "%.1f", band * surface.heightMillimetres)) mm \(applied)"
        }
        print("top seeks applied by strip width (all false here): \(widths.joined(separator: " · "))")
        // Bottom flicks fired by zone height: none of these steps is a flick, so any is false.
        let zones = [0.22, 0.28, 0.33, 0.38, 0.43, 0.48].map { band -> String in
            let fired = byStep.values.reduce(0) { $0 + flicks($1, surface: surface, band: band).fired }
            return "\(String(format: "%.0f", band * surface.heightMillimetres)) mm \(fired)"
        }
        print("bottom flicks fired by zone height (all false here): \(zones.joined(separator: " · "))")
        let falseAtDefault = byStep.filter { seeks($0.value, surface: surface).applied > 0 }.keys.sorted()
        if !falseAtDefault.isEmpty { print("false seeks at the default strip in: \(falseAtDefault.joined(separator: ", "))") }
        for (name, frames) in byStep.sorted(by: { $0.key < $1.key }) {
            guard let task = tasks[name] else { continue }
            let recording = CalibrationRecording(task: task, frames: frames)
            total.append(recording)
            let score = CalibrationAnalysis.score([recording], thresholds: GestureThresholds(), surface: surface)
            let result = task.shouldActivate
                ? "slides \(score.slidesCaught)/\(score.slides)" : "false starts \(score.falseStarts)/\(score.others)"
            let shown = peeks(frames, surface: surface)
            peekTotals[name.hasPrefix("hold") ? "wanted" : task.shouldActivate ? "slide" : "unwanted", default: 0] +=
                shown
            print("\(name.padding(toLength: 14, withPad: " ", startingAt: 0)) \(result), level shown at rest \(shown)")
        }
        let all = CalibrationAnalysis.score(total, thresholds: GestureThresholds(), surface: surface)
        print("total: slides \(all.slidesCaught)/\(all.slides), false starts \(all.falseStarts)/\(all.others)")
        print("level shown at rest: on hold steps \(peekTotals["wanted"] ?? 0), on taps, clicks, drags, typing, "
            + "scrolls \(peekTotals["unwanted"] ?? 0), before slides \(peekTotals["slide"] ?? 0)")
        print("bottom flicks fired \(flickTotals.fired) (all false here), sideways bottom touches judged \(flickTotals.judged)")
        print("top seeks started \(seekTotals.started) (all false here), sideways top touches turned away \(seekTotals.passed)")
    }
}
