import Foundation
import KenarCore

/// `Kenar --diagnose [--last=N]`: prints the newest edge touches from the diagnostics log with the reason each one
/// did or did not become a slide.
enum Diagnose {
    static func run(last count: Int) {
        guard let text = try? String(contentsOf: Diagnostics.file, encoding: .utf8) else {
            print("no edge touches recorded yet (\(Diagnostics.file.lastPathComponent))")
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let records = text.split(separator: "\n").compactMap {
            try? decoder.decode(TouchRecord.self, from: Data($0.utf8))
        }
        let shown = records.suffix(count)
        var tally: [String: Int] = [:]
        for record in shown { tally[record.verdict.rejection?.rawValue ?? "slide", default: 0] += 1 }
        print("\(shown.count) edge touches: " + tally.sorted { $0.value > $1.value }.map { "\($0.value) \($0.key)" }
            .joined(separator: ", "))
        let time = DateFormatter()
        time.dateFormat = "HH:mm:ss"
        for record in shown {
            let v = record.verdict
            let outcome = (v.rejection.map { "✗ \(reason($0, v))" } ?? "✓ slide")
                + (v.rejection != nil && v.shownLevel == true ? " · HUD shown" : "")
            print(
                "\(time.string(from: record.at))  \(v.edge.rawValue.padding(toLength: 5, withPad: " ", startingAt: 0)) "
                    + "\(record.action.rawValue.padding(toLength: 10, withPad: " ", startingAt: 0)) \(outcome)"
                    + String(format: "  [x %.3f, travel %.1f mm, drift %.1f mm, size %.2f, others %d/%d ignored",
                        v.startX, v.travelMillimetres, v.driftMillimetres, v.maxSize, v.ignoredContacts,
                        v.otherContacts)
                    + (v.maxElongation.map { String(format: ", shape %.1f, class %d", $0, v.fingerID ?? 0) } ?? "")
                    + "]")
        }
    }

    static func reason(_ rejection: EdgeRejection, _ v: EdgeVerdict) -> String {
        switch rejection {
        case .outsideBand: return "started just outside the edge band"
        case .button: return "the trackpad was pressed"
        case .size: return String(format: "looked like a palm (size %.2f)", v.maxSize)
        case .typing: return String(format: "typed %.0f ms before", v.sinceKeyAtTouchDown)
        case .drift: return String(format: "moved sideways %.1f mm", v.driftMillimetres)
        case .secondFinger: return "another finger was moving"
        case .window: return "rested too long before moving"
        case .lifted: return String(format: "lifted after %.1f mm", v.travelMillimetres)
        case .busy: return "another slide was running"
        case .palmGrew: return "grew to palm size right after starting: undone"
        case .clickUndo: return "a click right after starting: undone"
        case .fingerUndo: return "a second finger right after starting: undone"
        case .diagonal:
            return String(
                format: "moved diagonally (%.1f mm sideways for %.1f mm along)", v.driftMillimetres,
                abs(v.travelMillimetres))
        case .sideways: return String(format: "left the edge sideways (%.1f mm): undone", v.driftMillimetres)
        }
    }
}
