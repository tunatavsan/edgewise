import Foundation
import EdgewiseCore

/// `Edgewise --diagnose`: what Edgewise can use on this Mac, how it is set, and what the touch log says about the last 24
/// hours. Read-only: nothing is started that acts (the now-playing helper is started to see that it reports, and
/// stopped).
enum Diagnose {
    static let logPredicate = "subsystem == \"com.tavsan.edgewise\""

    @MainActor static func run() {
        health()
        settings()
        touches()
        print("More: /usr/bin/log show --last 1h --info --predicate '\(logPredicate)'")
    }

    // MARK: Health

    @MainActor private static func health() {
        print("Health")
        let framework = Multitouch.shared
        let records = TrackpadRecord.all()
        if framework.inputAvailable, let list = framework.createList?()?.takeRetainedValue(),
            let pick = TrackpadCatalog.devices(in: list, records: records).first
        {
            let surface = pick.record.surface
            print(
                "  trackpad: \(pick.record.displayName), \(SelfTest.format(surface.widthMillimetres, 1)) x "
                    + "\(SelfTest.format(surface.heightMillimetres, 1)) mm"
                    + (pick.record.isBuiltIn ? ", built-in" : ", external"))
        } else {
            print("  trackpad: none Edgewise can read" + (framework.inputAvailable ? "" : " (the framework is missing)"))
        }
        print("  Accessibility: \(Permissions.isAccessibilityGranted ? "granted" : "not granted")")

        let missing = framework.symbols.filter { !$0.resolved }
        var line = "  private symbols: \(framework.symbols.count - missing.count) of \(framework.symbols.count) "
            + "MultitouchSupport symbols found"
        if !missing.isEmpty {
            line += "; missing " + missing.map { $0.name + ($0.required ? "" : " (optional)") }.joined(separator: ", ")
        }
        print(line)
        print(
            "  system action symbols: CoreDockSendNotification \(SystemActionRoute.coreDockResolved ? "ok" : "missing"), "
                + "SACLockScreenImmediate \(SystemActionRoute.lockSymbolResolved ? "ok" : "missing")")

        guard MediaController.dylibURL() != nil else {
            print("  media helper: its library is missing (libEdgewiseNowPlaying.dylib)")
            return
        }
        let media = MediaController()
        let reports = ReportCount()
        media.start { item in reports.note(item) }
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline, !media.isHealthy {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        // One more beat for the first report to reach the main queue.
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let healthy = media.isHealthy
        media.stop()
        if healthy {
            print("  media helper: reporting (\(reports.playing ? "something is playing" : "nothing is playing"))")
        } else {
            print("  media helper: not reporting after 4 s")
        }
    }

    @MainActor private final class ReportCount {
        var playing = false
        func note(_ item: NowPlaying?) { playing = item != nil }
    }

    // MARK: Settings

    private static func settings() {
        let defaults = UserDefaults.standard
        let stored = defaults.data(forKey: Settings.storageKey)
        let legacy = defaults.data(forKey: Settings.legacyStorageKey)
        let settings = Settings.load(current: stored, legacy: legacy)
        let source =
            stored != nil ? "saved settings" : legacy != nil ? "Edgewise 1's settings, carried over" : "defaults (none saved)"
        print("Settings (\(Bundle.main.bundleIdentifier ?? "this binary’s own defaults domain"); \(source))")
        func on(_ value: Bool) -> String { value ? "on" : "off" }
        func bound(_ trigger: Trigger) -> String { settings.bindings[trigger].title }
        print("  Edgewise: \(on(settings.enabled))")
        print("  left edge: \(settings.edges.left.rawValue), right edge: \(settings.edges.right.rawValue)")
        print(
            "  bottom taps: \(on(settings.bottom.taps)) (left: \(bound(.bottomLeftTap)), middle: "
                + "\(bound(.bottomMiddleTap)), right: \(bound(.bottomRightTap)))")
        print(
            "  bottom flicks: \(on(settings.bottom.flicks)) (left: \(bound(.bottomFlickLeft)), right: "
                + "\(bound(.bottomFlickRight)))")
        print("  top edge: \(settings.top.mode.rawValue)")
        print(
            "  corner double taps: \(on(settings.corners.enabled)) (top left: \(bound(.topLeftDoubleTap)), top right: "
                + "\(bound(.topRightDoubleTap)))")
        print("  volume and brightness keys: \(settings.keys.handleMediaKeys ? "handled by Edgewise" : "left to macOS")")
        print("  calibrated: \(settings.calibratedAt.map { ISO8601DateFormatter().string(from: $0) } ?? "never")")
    }

    // MARK: Touch log

    private static func touches() {
        let since = Date().addingTimeInterval(-24 * 3600)
        let (records, skipped) = VerdictLog.read(since: since)
        print("Last 24 hours (\(VerdictLog.file.lastPathComponent), \(VerdictLog.previousFile.lastPathComponent))")
        print("  \(records.count) verdicts; \(skipped) lines skipped (not a Edgewise 2 verdict)")
        var accepted: [String: Int] = [:]
        var rejected: [String: Int] = [:]
        for record in records {
            let verdict = record.verdict
            if verdict.accepted {
                accepted[verdict.kind.rawValue, default: 0] += 1
            } else {
                rejected["\(verdict.kind.rawValue): \(verdict.reason ?? "?")", default: 0] += 1
            }
        }
        print("  accepted: \(list(accepted))")
        print("  rejected: \(list(rejected))")
        let last = records.suffix(15)
        guard !last.isEmpty else { return }
        print("  last \(last.count):")
        let time = DateFormatter()
        time.dateFormat = "HH:mm:ss"
        for record in last {
            let verdict = record.verdict
            let place = verdict.label.map { " \($0)" } ?? ""
            let outcome = verdict.accepted ? "accepted" : "rejected: \(verdict.reason ?? "?")"
            var numbers: [String] = []
            if let travel = verdict.numbers["travelMillimetres"] { numbers.append(String(format: "%.1f mm", travel)) }
            if let milliseconds = verdict.numbers["milliseconds"] {
                numbers.append(String(format: "%.0f ms", milliseconds))
            }
            if let size = verdict.numbers["maxSize"] { numbers.append(String(format: "size %.2f", size)) }
            let detail = numbers.isEmpty ? "" : "  [\(numbers.joined(separator: ", "))]"
            print("    \(time.string(from: record.at))  \(verdict.kind.rawValue)\(place)  \(outcome)\(detail)")
        }
    }

    private static func list(_ counts: [String: Int]) -> String {
        guard !counts.isEmpty else { return "none" }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { "\($0.key) \($0.value)" }.joined(separator: ", ")
    }
}
