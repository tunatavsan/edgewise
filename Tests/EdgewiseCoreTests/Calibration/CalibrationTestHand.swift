import Foundation

@testable import EdgewiseCore

/// Builds frames the way a hand would make them, 8 ms apart, on the 14-inch pad. Positions are pad shares.
struct CalibrationTestHand {
    var time = 1000.0
    var frames: [RecordedFrame] = []
    var step = ""
    var number = 0

    static let width = 124.8
    static let height = 76.8
    static func wide(_ millimetres: Double) -> Double { millimetres / width }
    static func high(_ millimetres: Double) -> Double { millimetres / height }

    mutating func add(_ contacts: [Contact], sinceKey: Double = .infinity, advance: Double = 8, button: Bool = false) {
        number += 1
        frames.append(
            RecordedFrame(
                step: step, t: time, number: number,
                frame: Frame(time: time, contacts: contacts, buttonDown: button, sinceKeyPress: sinceKey)))
        time += advance
    }

    /// One finger along `points`, then a lifting frame and an empty one.
    mutating func touch(
        _ points: [(Double, Double)], id: Int = 1, size: Double = 0.8, elongation: Double = 1,
        sinceKey: Double = .infinity, button: Bool = false
    ) {
        for (x, y) in points {
            add([Contact(id: id, x: x, y: y, size: size, elongation: elongation)], sinceKey: sinceKey, button: button)
        }
        let last = points.last ?? (0.5, 0.5)
        add([Contact(id: id, x: last.0, y: last.1, size: size, elongation: elongation, lifting: true)], sinceKey: sinceKey)
        add([], sinceKey: sinceKey)
    }

    /// Empty frames for `milliseconds`, 50 ms apart.
    mutating func idle(_ milliseconds: Double) {
        var left = milliseconds
        while left > 0 {
            add([], advance: min(50, left))
            left -= 50
        }
    }

    /// A quiet everyday-use step: the pointer step ran and nothing fired. A proposal may only widen a zone when the
    /// recording holds such a step (or typing), so a test about widening needs one.
    mutating func quietEverydayUse() {
        step = "pointer"
        idle(2000)
    }

    // Shapes

    static func rest(_ x: Double, _ y: Double, milliseconds: Double) -> [(Double, Double)] {
        Array(repeating: (x, y), count: Int(milliseconds / 8))
    }

    static func line(from: (Double, Double), to: (Double, Double), steps: Int) -> [(Double, Double)] {
        (1...steps).map { i in
            let f = Double(i) / Double(steps)
            return (from.0 + (to.0 - from.0) * f, from.1 + (to.1 - from.1) * f)
        }
    }

    /// A vertical slide `millimetres` from the right or left edge, up.
    mutating func slide(_ edge: Edge, millimetresFromEdge: Double, from y: Double = 0.3, to endY: Double = 0.65) {
        let x = edge == .right ? 1 - Self.wide(millimetresFromEdge) : Self.wide(millimetresFromEdge)
        touch(Self.rest(x, y, milliseconds: 16) + Self.line(from: (x, y), to: (x, endY), steps: 20))
        idle(200)
    }

    mutating func tap(x: Double, y: Double = 0.05, milliseconds: Double = 64) {
        touch(Self.rest(x, y, milliseconds: milliseconds))
        idle(400)
    }

    mutating func flick(from: Double, to: Double, y: Double = 0.05) {
        touch([(from, y)] + Self.line(from: (from, y), to: (to, y), steps: 20))
        idle(400)
    }

    mutating func scrub(x: Double = 0.5, y: Double = 0.95, held: Double = 240, millimetres: Double = 14) {
        touch(Self.rest(x, y, milliseconds: held) + Self.line(from: (x, y), to: (x + Self.wide(millimetres), y), steps: 6))
        idle(300)
    }

    mutating func cornerTap(x: Double = 0.97, y: Double = 0.96) {
        touch(Self.rest(x, y, milliseconds: 64))
        idle(100)
    }

    var recording: Recording {
        Recording(
            devices: [RecordingDevice(family: 109, builtIn: true, widthMillimetres: Self.width, heightMillimetres: Self.height)],
            frames: frames)
    }

    /// Feeds every frame to a session; returns everything it completed.
    @discardableResult
    func feed(_ session: inout CalibrationSession) -> [CalibrationAttempt] {
        frames.flatMap { session.feed($0.frame) }
    }
}
