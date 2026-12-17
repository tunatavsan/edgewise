import CoreGraphics
import Foundation
import EdgewiseCore

/// `Edgewise --selftest [--seconds=N]`: reads the trackpad through the gesture pipeline for N seconds (10 by default) and
/// prints every event and verdict as it happens, then a summary. Nothing is performed: no action, level, HUD, haptic
/// or pointer freeze, and nothing is written to the touch log.
enum SelfTest {
    @MainActor static func run() {
        let seconds =
            CommandLine.arguments.compactMap { argument -> Double? in
                guard argument.hasPrefix("--seconds=") else { return nil }
                return Double(argument.dropFirst("--seconds=".count))
            }.first.map { max($0, 0.5) } ?? 10
        let defaults = UserDefaults.standard
        let settings = Settings.load(
            current: defaults.data(forKey: Settings.storageKey), legacy: defaults.data(forKey: Settings.legacyStorageKey))
        print("selftest: reading the trackpad for \(format(seconds, 1)) s; nothing is performed")
        let probe = Probe(configuration: GestureConfiguration(settings))
        let input = TrackpadInput()
        input.start(
            onFrame: { frame, trackpad in probe.feed(frame, trackpad) },
            onChange: { trackpad in
                guard let trackpad else { return print("trackpad: none found") }
                print(
                    "trackpad: \(trackpad.name), \(format(trackpad.surface.widthMillimetres, 1)) x "
                        + "\(format(trackpad.surface.heightMillimetres, 1)) mm, "
                        + (trackpad.isBuiltIn ? "built-in" : "external"))
            })
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: min(end, Date().addingTimeInterval(0.1))) }
        input.stop()
        if let problem = input.problem { print("problem: \(problem)") }
        probe.summary(seconds: seconds)
    }

    static func format(_ value: Double, _ decimals: Int) -> String { String(format: "%.\(decimals)f", value) }

    /// The pipeline and the tallies, on one serial queue.
    private final class Probe: @unchecked Sendable {
        private let queue = DispatchQueue(label: "edgewise.selftest", qos: .userInteractive)
        private let configuration: GestureConfiguration
        // queue only
        private var pipeline: GesturePipeline?
        private var frames = 0
        private var touching = 0
        private var intervals: [Double] = []
        private var lastTime: Double?
        private var firstTime: Double?
        private var events: [String: Int] = [:]
        private var accepted: [String: Int] = [:]
        private var rejected: [String: Int] = [:]

        init(configuration: GestureConfiguration) { self.configuration = configuration }

        func feed(_ frame: Frame, _ trackpad: TrackpadInfo) {
            queue.async { self.process(frame, trackpad) }
        }

        private func process(_ frame: Frame, _ trackpad: TrackpadInfo) {
            if pipeline?.surface != trackpad.surface {
                pipeline = GesturePipeline(configuration: configuration, surface: trackpad.surface)
            }
            frames += 1
            if !frame.contacts.isEmpty { touching += 1 }
            if let lastTime, frame.time > lastTime, frame.time - lastTime < 100 { intervals.append(frame.time - lastTime) }
            lastTime = frame.time
            if firstTime == nil { firstTime = frame.time }
            let at = String(format: "%8.3f s", (frame.time - (firstTime ?? frame.time)) / 1000)
            for event in pipeline!.feed(frame) {
                let (kind, text) = Self.describe(event)
                events[kind, default: 0] += 1
                print("\(at)  event    \(text)")
            }
            for verdict in pipeline!.drainVerdicts() {
                let label = verdict.label.map { " \($0)" } ?? ""
                if verdict.accepted {
                    accepted[verdict.kind.rawValue, default: 0] += 1
                } else {
                    rejected["\(verdict.kind.rawValue): \(verdict.reason ?? "?")", default: 0] += 1
                }
                let outcome = verdict.accepted ? "accepted" : "rejected (\(verdict.reason ?? "?"))"
                let travel = verdict.numbers["travelMillimetres"].map { String(format: ", %.1f mm", $0) } ?? ""
                let milliseconds = verdict.numbers["milliseconds"].map { String(format: ", %.0f ms", $0) } ?? ""
                print("\(at)  verdict  \(verdict.kind.rawValue)\(label) \(outcome)\(travel)\(milliseconds)")
            }
        }

        private static func describe(_ event: GestureEvent) -> (kind: String, text: String) {
            switch event {
            case .edge(let edge):
                switch edge {
                case .touched(let side): return ("edge", "edge touched \(side.rawValue)")
                case .released(let side): return ("edge", "edge released \(side.rawValue)")
                case .began(let side): return ("edge", "edge began \(side.rawValue)")
                case .moved(let side, let delta): return ("edge", String(format: "edge moved %@ %+.3f", side.rawValue, delta))
                case .ended(let side): return ("edge", "edge ended \(side.rawValue)")
                case .cancelled(let side, let revert): return ("edge", "edge cancelled \(side.rawValue) revert \(revert)")
                }
            case .bottomTap(let zone): return ("bottomTap", "bottom tap \(zone.rawValue)")
            case .bottomFlick(let direction): return ("bottomFlick", "bottom flick \(direction.rawValue)")
            case .cornerDoubleTap(let corner): return ("cornerDoubleTap", "corner double tap \(corner.rawValue)")
            case .scrub(let scrub):
                switch scrub {
                case .armed: return ("scrub", "scrub armed")
                case .began: return ("scrub", "scrub began")
                case .moved(let millimetres): return ("scrub", String(format: "scrub moved %+.1f mm", millimetres))
                case .aimed(let x, let y):
                    let choice = PlacementPad.choice(displacement: CGVector(dx: x, dy: y))
                    return ("scrub", String(format: "scrub aimed %+.1f, %+.1f mm (%@)", x, y, "\(choice)"))
                case .ended: return ("scrub", "scrub ended")
                case .cancelled: return ("scrub", "scrub cancelled")
                }
            }
        }

        func summary(seconds: Double) {
            queue.sync {
                print("summary")
                print("  frames \(frames), touching \(touching)")
                if intervals.isEmpty {
                    print("  frame rate: - (no touches)")
                } else {
                    let sorted = intervals.sorted()
                    let median = sorted[sorted.count / 2]
                    print("  frame rate: \(SelfTest.format(1000 / median, 0)) Hz while touching (median interval \(SelfTest.format(median, 1)) ms)")
                }
                print("  events: \(Self.list(events))")
                print("  accepted: \(Self.list(accepted))")
                print("  rejected: \(Self.list(rejected))")
            }
        }

        private static func list(_ counts: [String: Int]) -> String {
            guard !counts.isEmpty else { return "none" }
            return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        }
    }
}
