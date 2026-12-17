import Foundation
import EdgewiseCore

/// `Edgewise --now-playing[=seconds] [--seek-here] [--kill-helper]`: prints what the helper reports, without artwork
/// bytes. With `--seek-here` it sends one seek to the current position (the only command that cannot change what
/// plays) and prints the result and the next report. With `--kill-helper` it kills the helper once, two seconds in,
/// and prints whether a new one reports.
enum MediaProbe {
    @MainActor static func run() {
        let arguments = CommandLine.arguments
        let seconds =
            arguments.compactMap { argument -> Double? in
                guard argument.hasPrefix("--now-playing=") else { return nil }
                return Double(argument.dropFirst("--now-playing=".count))
            }.first ?? 10
        let seekHere = arguments.contains("--seek-here")
        let killHelper = arguments.contains("--kill-helper")

        let controller = MediaController()
        let state = ProbeState()
        controller.start { report in
            print("report: \(describe(report))")
            state.afterSeek(report)
            state.maybeSeek(report, enabled: seekHere, controller: controller)
        }
        print("helper dylib: \(MediaController.dylibURL() != nil ? "found" : "MISSING")")
        let start = Date()
        var killed = false
        while Date().timeIntervalSince(start) < seconds {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            if killHelper, !killed, Date().timeIntervalSince(start) > 2, let pid = controller.helperProcessID {
                killed = true
                print("kill-helper: killing helper process \(pid)")
                kill(pid, SIGKILL)
            }
        }
        if killHelper { print("kill-helper: helper process now \(controller.helperProcessID.map(String.init) ?? "none")") }
        print("healthy at the end: \(controller.isHealthy)")
        controller.stop()
    }

    static func describe(_ report: NowPlaying?) -> String {
        guard let report else { return "nothing playing" }
        func number(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "nil" }
        return "bundle=\(report.bundleID ?? "nil") titleLength=\(report.title.count) duration=\(number(report.duration)) "
            + "elapsed=\(number(report.elapsed)) rate=\(number(report.rate)) ad=\(report.isAdvertisement) "
            + "artworkBytes=\(report.artwork?.count ?? 0)"
    }
}

@MainActor private final class ProbeState {
    var sent = false
    var target: Double?
    var sentAt = Date()

    func maybeSeek(_ report: NowPlaying?, enabled: Bool, controller: MediaController) {
        guard enabled, !sent, let report, let position = report.position(at: Date()), report.duration != nil else {
            return
        }
        sent = true
        target = position
        sentAt = Date()
        print(String(format: "seek-here: sending a seek to %.2f", position))
        controller.send(.seek(to: position)) { result in print("seek-here result: \(result)") }
    }

    /// A player that is already where the seek says may send no new report at all (its numbers still extrapolate to
    /// the right place), so "no report" is not a failure; a report that does come is compared with the target.
    func afterSeek(_ report: NowPlaying?) {
        guard sent, let target, let report, let elapsed = report.elapsed else { return }
        print(
            String(
                format: "seek-here: report after the seek: elapsed %.2f, target %.2f, difference %.2f", elapsed, target,
                elapsed - target))
    }
}
