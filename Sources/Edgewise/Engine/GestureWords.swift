import Foundation
import EdgewiseCore

/// What the "Recent gestures" list says about a verdict. Only touches that clearly tried a gesture are worth a line:
/// a slide, scrub or flick that moved at least `triedMillimetres`, or a tap with a tap's shape. Ordinary use of the
/// trackpad (the pointer crossing an edge, a click, two-finger scrolling, a resting palm) never shows up.
enum GestureWords {
    static let triedMillimetres = 3.0
    /// A bottom-edge touch still moving this fast as it lifted was flicked; the pointer settles onto its target first
    /// (`BottomSwipe.minimumLiftSpeed`).
    static let flickLiftSpeed = 35.0
    static let flickMilliseconds = 550.0

    /// The line for a verdict that was turned down, or nil when it is not worth one. Accepted verdicts are reported
    /// by whatever they did, not here.
    static func rejection(_ verdict: GestureVerdict) -> GestureLogEntry? {
        guard !verdict.accepted, let reason = verdict.reason, let words = words(for: reason, verdict) else {
            return nil
        }
        let travel = abs(verdict.numbers["travelMillimetres"] ?? 0)
        switch verdict.kind {
        case .bottomTap, .cornerTap:
            // Only reasons given to a touch that had a tap's shape reach here (typing, cooldown).
            guard reason == "typing" || reason == "cooldown" else { return nil }
        case .bottomFlick:
            let speed = verdict.numbers["liftSpeed"] ?? 0
            let milliseconds = verdict.numbers["milliseconds"] ?? .infinity
            guard travel >= triedMillimetres, speed >= flickLiftSpeed, milliseconds <= flickMilliseconds else {
                return nil
            }
        case .edgeSlide, .topScrub:
            guard travel >= triedMillimetres else { return nil }
        }
        return GestureLogEntry(
            title: "Ignored: \(words.short)", detail: "\(place(of: verdict)) · \(words.detail)", symbol: words.symbol,
            accepted: false)
    }

    /// Where the touch was, in words ("Right edge", "Bottom middle").
    static func place(of verdict: GestureVerdict) -> String {
        let label = verdict.label ?? ""
        switch verdict.kind {
        case .edgeSlide: return label == "left" ? "Left edge" : "Right edge"
        case .bottomTap: return "Bottom \(label.isEmpty ? "strip" : label)"
        case .bottomFlick: return "Bottom edge"
        case .topScrub: return "Top edge"
        case .cornerTap: return label == Corner.topLeft.rawValue ? "Top-left corner" : "Top-right corner"
        }
    }

    private struct Words {
        var short: String
        var detail: String
        var symbol: String
    }

    /// Plain words for the reasons shown; nil for reasons that mean ordinary use rather than a near miss.
    private static func words(for reason: String, _ verdict: GestureVerdict) -> Words? {
        let numbers = verdict.numbers
        switch reason {
        case "typing":
            let since = numbers["sinceKeyMilliseconds"].map { String(format: "%.1f s after a key", $0 / 1000) }
            return Words(short: "typing", detail: since ?? "just after a key", symbol: "keyboard")
        case "cooldown":
            return Words(short: "too soon", detail: "right after the last one", symbol: "timer")
        case "size":
            return Words(short: "palm", detail: "contact too large", symbol: "hand.raised")
        case "palmGrew":
            return Words(short: "palm", detail: "grew to a palm right after starting", symbol: "hand.raised")
        case "clickUndo":
            return Words(short: "click", detail: "a click came right after starting", symbol: "cursorarrow.click")
        case "fingerUndo":
            return Words(
                short: "second finger", detail: "another finger came right after starting", symbol: "hand.point.up")
        case "sideways":
            let drift = numbers["driftMillimetres"].map { String(format: "moved %.0f mm sideways", $0) }
            return Words(short: "left the edge", detail: drift ?? "moved sideways", symbol: "arrow.left.and.right")
        case "window":
            return Words(short: "rested too long", detail: "rested before sliding", symbol: "hourglass")
        case "dropped":
            return Words(short: "left the top", detail: "slid down off the strip", symbol: "arrow.down")
        case "short" where verdict.kind == .bottomFlick:
            let travel = numbers["travelMillimetres"].map { String(format: "a %.0f mm flick is too short", $0) }
            return Words(short: "too short", detail: travel ?? "flick too short", symbol: "arrow.left.and.right")
        case "crooked" where verdict.kind == .bottomFlick:
            return Words(short: "not straight", detail: "the flick went up or down", symbol: "arrow.left.and.right")
        default:
            return nil
        }
    }

    /// The line for a slide that ended, with where the level got to.
    static func slide(edge: String, action: EdgeAction, readout: LevelReadout) -> GestureLogEntry? {
        let title = edge == "left" ? "Slide on the left edge" : "Slide on the right edge"
        switch action {
        case .volume:
            let level =
                readout.muted ? "Volume muted" : readout.volume.map { "Volume \(Int(($0 * 100).rounded())) %" } ?? "Volume"
            return GestureLogEntry(title: title, detail: level, symbol: "speaker.wave.2.fill", accepted: true)
        case .brightness:
            let level =
                readout.nits.map { "Brightness \(Int($0)) nits" }
                ?? readout.brightness.map { "Brightness \(Int(($0 * 100).rounded())) %" } ?? "Brightness"
            return GestureLogEntry(title: title, detail: level, symbol: "sun.max.fill", accepted: true)
        case .off:
            return nil
        }
    }
}

/// Keeps the recent list readable: at most `perSecond` lines a second.
struct RecentThrottle {
    static let perSecond = 2
    private var times: [Date] = []

    mutating func allow(at date: Date = Date()) -> Bool {
        times.removeAll { date.timeIntervalSince($0) >= 1 }
        guard times.count < Self.perSecond else { return false }
        times.append(date)
        return true
    }
}
