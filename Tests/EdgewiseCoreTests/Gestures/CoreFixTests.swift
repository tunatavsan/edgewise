import Foundation
import Testing

@testable import EdgewiseCore

// Counterexamples a blind review found in the gesture core, each with the rule it breaks.

private func contact(
    _ id: Int, _ x: Double, _ y: Double, size: Double = 0.8, lifting: Bool = false
) -> Contact {
    Contact(id: id, x: x, y: y, size: size, lifting: lifting)
}

private func has(_ events: [GestureEvent], _ wanted: GestureEvent) -> Bool { events.contains(wanted) }

private func anyTap(_ events: [GestureEvent]) -> Bool {
    events.contains { if case .bottomTap = $0 { true } else { false } }
}

private func anyFlick(_ events: [GestureEvent]) -> Bool {
    events.contains { if case .bottomFlick = $0 { true } else { false } }
}

private func anyDoubleTap(_ events: [GestureEvent]) -> Bool {
    events.contains { if case .cornerDoubleTap = $0 { true } else { false } }
}

/// A finger rests 240 ms in the top strip (armed), then slides sideways until the scrub has begun.
private func beganScrub(_ rig: inout Rig) -> Double {
    for _ in 0..<30 { rig.frame([contact(1, 0.5, 0.95)]) }
    for i in 1...6 { rig.frame([contact(1, 0.5 + wide(Double(i) * 2), 0.95)]) }
    return 0.5 + wide(12)
}

@Suite struct OneGestureAtATimeTests {
    @Test func aFingerSlidingTheLeftEdgeDuringAScrubDoesNotStartASlide() {
        var rig = Rig()
        let startX = beganScrub(&rig)
        #expect(has(rig.events, .scrub(.began)))
        rig.frame([contact(1, startX, 0.95), contact(2, 0.03, 0.2)])
        for k in 1...20 {
            rig.frame([contact(1, startX + wide(Double(k)), 0.95), contact(2, 0.03, 0.2 + high(Double(k) * 0.75))])
        }
        #expect(!has(rig.events, .edge(.began(.left))))
        #expect(has(rig.events, .scrub(.cancelled)))
    }

    @Test func aSlideDoesNotStartWhileAPausedScrubStillRuns() {
        var rig = Rig()
        let startX = beganScrub(&rig)
        // The scrub's finger pauses for 100 ms: to the edge recogniser it is a still hand, no second finger.
        for _ in 0..<12 { rig.frame([contact(1, startX, 0.95)]) }
        for k in 0..<12 {
            rig.frame([contact(1, startX, 0.95), contact(2, 0.03, 0.3 + high(Double(k) * 0.4))])
        }
        #expect(!has(rig.events, .edge(.began(.left))))
    }

    @Test func aMovingFingerInTheLowerHalfStopsTheScrub() {
        var rig = Rig()
        let startX = beganScrub(&rig)
        for k in 1...10 {
            rig.frame([contact(1, startX + wide(Double(k)), 0.95), contact(2, 0.5, 0.3 + high(Double(k)))])
        }
        #expect(has(rig.events, .scrub(.cancelled)))
        #expect(!has(rig.events, .scrub(.ended)))
        let verdict = rig.drain().first { $0.kind == .topScrub }
        #expect(verdict?.reason == "secondFinger")
    }

    @Test func aThumbRestingInTheLowerHalfDoesNotStopTheScrub() {
        var rig = Rig()
        // The thumb is down first, then the scrub's finger lands; the thumb jitters by under a millimetre.
        for _ in 0..<10 { rig.frame([contact(2, 0.5, 0.3, size: 1.0)]) }
        for _ in 0..<30 { rig.frame([contact(2, 0.5, 0.3, size: 1.0), contact(1, 0.5, 0.95)]) }
        for i in 1...8 {
            let jitter = i.isMultiple(of: 2) ? 0.0 : wide(0.4)
            rig.frame([contact(2, 0.5 + jitter, 0.3, size: 1.0), contact(1, 0.5 + wide(Double(i) * 2), 0.95)])
        }
        rig.frame([contact(2, 0.5, 0.3, size: 1.0), contact(1, 0.5 + wide(16), 0.95, lifting: true)])
        rig.frame([contact(2, 0.5, 0.3, size: 1.0)])
        #expect(has(rig.events, .scrub(.began)))
        #expect(has(rig.events, .scrub(.ended)))
        #expect(!has(rig.events, .scrub(.cancelled)))
    }

    @Test func aFingerLandingInTheLowerHalfAndMovingStopsAScrubOnlyOnceItMoves() {
        var rig = Rig()
        let startX = beganScrub(&rig)
        // Lands low and still: a thumb. It does not cancel while it stays put.
        for k in 1...6 { rig.frame([contact(1, startX + wide(Double(k)), 0.95), contact(2, 0.5, 0.3)]) }
        #expect(!has(rig.events, .scrub(.cancelled)))
        // Then it slides 5 mm: a second finger.
        for k in 1...6 {
            rig.frame([contact(1, startX + wide(Double(6 + k)), 0.95), contact(2, 0.5, 0.3 + high(Double(k)))])
        }
        #expect(has(rig.events, .scrub(.cancelled)))
    }
}

@Suite struct TypingDuringATouchTests {
    @Test func aKeyDuringABottomTapTurnsItDown() {
        var rig = Rig()
        rig.frame([contact(1, 0.5, 0.05)])
        for _ in 0..<12 { rig.frame([contact(1, 0.5, 0.05)], sinceKey: 0) }
        rig.frame([contact(1, 0.5, 0.05, lifting: true)], sinceKey: 100)
        rig.frame([], sinceKey: 108)
        #expect(!anyTap(rig.events))
        let verdict = rig.drain().first { $0.kind == .bottomTap }
        #expect(verdict?.reason == "typing")
    }

    @Test func aKeyDuringAFlickTurnsItDown() {
        var rig = Rig()
        rig.frame([contact(1, 0.4, 0.1)])
        // A key goes down 24 ms into the flick.
        for k in 1...10 {
            rig.frame([contact(1, 0.4 + wide(Double(k) * 1.5), 0.1)], sinceKey: k < 3 ? .infinity : Double(k - 3) * 8)
        }
        rig.frame([contact(1, 0.4 + wide(15), 0.1, lifting: true)], sinceKey: 64)
        rig.frame([], sinceKey: 72)
        #expect(!anyFlick(rig.events))
        let verdict = rig.drain().first { $0.kind == .bottomFlick }
        #expect(verdict?.reason == "typing")
    }

    @Test func aFlickWithoutAKeyStillActs() {
        var rig = Rig()
        rig.frame([contact(1, 0.4, 0.1)])
        for k in 1...10 { rig.frame([contact(1, 0.4 + wide(Double(k) * 1.5), 0.1)]) }
        rig.frame([contact(1, 0.4 + wide(15), 0.1, lifting: true)])
        rig.frame([])
        #expect(has(rig.events, .bottomFlick(.right)))
    }

    @Test func aKeyBeforeTheScrubBeganStopsIt() {
        var rig = Rig()
        for _ in 0..<30 { rig.frame([contact(1, 0.5, 0.95)]) }
        for i in 1...6 { rig.frame([contact(1, 0.5 + wide(Double(i) * 2), 0.95)], sinceKey: Double(i) * 8) }
        #expect(!has(rig.events, .scrub(.began)))
        let verdict = rig.drain().first { $0.kind == .topScrub }
        #expect(verdict?.reason == "typing")
    }

    @Test func aKeyDuringARunningScrubDoesNotStopIt() {
        var rig = Rig()
        let startX = beganScrub(&rig)
        for k in 1...6 { rig.frame([contact(1, startX + wide(Double(k)), 0.95)], sinceKey: Double(k) * 8) }
        rig.frame([contact(1, startX + wide(7), 0.95, lifting: true)], sinceKey: 56)
        rig.frame([], sinceKey: 64)
        #expect(has(rig.events, .scrub(.ended)))
        #expect(!has(rig.events, .scrub(.cancelled)))
    }

    @Test func aKeyDuringTheSecondCornerTapVoidsTheDoubleTap() {
        var rig = Rig()
        for round in 0..<2 {
            // The key goes down 16 ms after the second tap landed.
            rig.frame([contact(1, 0.97, 0.96)])
            rig.frame([contact(1, 0.97, 0.96)])
            for k in 0..<4 { rig.frame([contact(1, 0.97, 0.96)], sinceKey: round == 1 ? Double(k) * 8 : .infinity) }
            rig.frame([contact(1, 0.97, 0.96, lifting: true)], sinceKey: round == 1 ? 50 : .infinity)
            rig.frame([], sinceKey: round == 1 ? 58 : .infinity)
            rig.wait(80)
        }
        #expect(!anyDoubleTap(rig.events))
        #expect(rig.drain().contains { $0.kind == .cornerTap && $0.reason == "typing" })
    }
}

@Suite struct ScrubKeyQuietTests {
    @Test func aScrubLandingInsideTheKeyQuietIsTurnedDown() {
        // 760 ms after a key: inside the default 800 ms (the old hard-coded 750 let it through).
        var rig = Rig()
        rig.touch(rest(0.5, 0.95, milliseconds: 240) + stroke(from: (0.5, 0.95), to: (0.5 + wide(14), 0.95), steps: 6), sinceKey: 760)
        #expect(!has(rig.events, .scrub(.began)))
        #expect(rig.drain().first { $0.kind == .topScrub }?.reason == "typing")
    }

    @Test func theScrubFollowsAChangedKeyQuiet() {
        var configuration = GestureConfiguration()
        var rig = Rig(configuration)
        configuration.thresholds.keyQuietMilliseconds = 1500
        _ = rig.pipeline.apply(configuration)
        rig.touch(rest(0.5, 0.95, milliseconds: 240) + stroke(from: (0.5, 0.95), to: (0.5 + wide(14), 0.95), steps: 6), sinceKey: 1000)
        #expect(!has(rig.events, .scrub(.began)))
        rig.wait(400)
        configuration.thresholds.keyQuietMilliseconds = 500
        _ = rig.pipeline.apply(configuration)
        rig.touch(rest(0.5, 0.95, milliseconds: 240) + stroke(from: (0.5, 0.95), to: (0.5 + wide(14), 0.95), steps: 6), sinceKey: 600)
        #expect(has(rig.events, .scrub(.began)))
    }
}

@Suite struct OutermostStripTypingTests {
    // 900 ms after a key: past the 800 ms quiet, inside the 1250 ms the outermost 1.5 % of the width needs.
    @Test func aTapInTheOutermostStripNeedsTheLongerQuiet() {
        var rig = Rig()
        rig.touch(rest(0.005, 0.05, milliseconds: 64), sinceKey: 900)
        #expect(!anyTap(rig.events))
        #expect(rig.drain().first { $0.kind == .bottomTap }?.reason == "typing")
        rig.wait(500)
        rig.touch(rest(0.5, 0.05, milliseconds: 64), sinceKey: 900)
        #expect(anyTap(rig.events))
    }

    @Test func aFlickInTheOutermostStripNeedsTheLongerQuiet() {
        func flick(from x: Double, _ rig: inout Rig) {
            rig.frame([contact(1, x, 0.1)], sinceKey: 900)
            for k in 1...10 { rig.frame([contact(1, x + wide(Double(k) * 1.5), 0.1)], sinceKey: 900) }
            rig.frame([contact(1, x + wide(15), 0.1, lifting: true)], sinceKey: 900)
            rig.frame([], sinceKey: 900)
            rig.wait(500)
        }
        var rig = Rig()
        flick(from: 0.005, &rig)
        #expect(!anyFlick(rig.events))
        flick(from: 0.4, &rig)
        #expect(anyFlick(rig.events))
    }

    @Test func aCornerDoubleTapInTheOutermostStripNeedsTheLongerQuiet() {
        func doubleTap(at x: Double, _ rig: inout Rig) {
            for _ in 0..<2 {
                rig.touch(rest(x, 0.96, milliseconds: 48), sinceKey: 900)
                rig.wait(80)
            }
            rig.wait(600)
        }
        var rig = Rig()
        doubleTap(at: 0.005, &rig)
        #expect(!anyDoubleTap(rig.events))
        doubleTap(at: 0.05, &rig)
        #expect(has(rig.events, .cornerDoubleTap(.topLeft)))
    }
}

@Suite struct EdgeOffStillCountsTests {
    private func rightSlide(leftEdge: Bool, leftFingerMoves: Bool) -> [GestureEvent] {
        var configuration = GestureConfiguration()
        configuration.leftEdge = leftEdge
        var rig = Rig(configuration)
        // The finger in the left band is down well before the slide starts.
        for _ in 0..<40 { rig.frame([contact(1, 0.05, 0.5)]) }
        rig.frame([contact(1, 0.05, 0.5), contact(2, 0.95, 0.5)])
        for k in 1...20 {
            let y = leftFingerMoves ? 0.5 + high(Double(k) * 0.5) : 0.5
            rig.frame([contact(1, 0.05 + (leftFingerMoves ? wide(Double(k)) : 0), y), contact(2, 0.95, 0.5 + high(Double(k)))])
        }
        return rig.events
    }

    @Test func aMovingFingerInTheBandOfAnOffEdgeBlocksTheOtherEdge() {
        #expect(!has(rightSlide(leftEdge: false, leftFingerMoves: true), .edge(.began(.right))))
        // The same hand with the left edge on is turned down too: both edges answer alike.
        #expect(!has(rightSlide(leftEdge: true, leftFingerMoves: true), .edge(.began(.right))))
    }

    @Test func aStillFingerInTheBandOfAnOffEdgeIsARestingHand() {
        #expect(has(rightSlide(leftEdge: false, leftFingerMoves: false), .edge(.began(.right))))
    }
}

@Suite struct PeekAndLiftTests {
    @Test func theLevelDoesNotPeekOnALiftingFrame() {
        var rig = Rig()
        // 15 frames of rest are 112 ms; the lifting frame would be the first at 120 ms.
        for _ in 0..<15 { rig.frame([contact(1, 0.03, 0.5)]) }
        rig.frame([contact(1, 0.03, 0.5, lifting: true)])
        rig.frame([])
        #expect(!has(rig.events, .edge(.touched(.left))))
    }

    @Test func aTouchThatFlickersLiftingAndBackIsNotANewTouchDown() {
        var rig = Rig()
        for _ in 0..<6 { rig.frame([contact(1, 0.97, 0.96)]) }
        rig.frame([contact(1, 0.97, 0.96, lifting: true)])
        for _ in 0..<6 { rig.frame([contact(1, 0.97, 0.96)]) }
        rig.frame([contact(1, 0.97, 0.96, lifting: true)])
        rig.frame([])
        #expect(!anyDoubleTap(rig.events))
        #expect(rig.drain().filter { $0.kind == .cornerTap }.count == 1)
    }

    @Test func anIdThatFlickeredBackCountsAsNewOnceItHasLeft() {
        var rig = Rig()
        for _ in 0..<2 {
            for _ in 0..<6 { rig.frame([contact(1, 0.97, 0.96)]) }
            rig.frame([contact(1, 0.97, 0.96, lifting: true)])
            rig.frame([])
            rig.wait(80)
        }
        #expect(has(rig.events, .cornerDoubleTap(.topRight)))
    }
}

@Suite struct FlickZoneWordingTests {
    // The docs say a flick starts anywhere up to `flickZone`, strip included; tap and flick differ by movement.
    @Test func aFlickMayStartInsideTheTapStrip() {
        var rig = Rig()
        rig.frame([contact(1, 0.4, 0.05)])
        for k in 1...10 { rig.frame([contact(1, 0.4 + wide(Double(k) * 1.5), 0.05)]) }
        rig.frame([contact(1, 0.4 + wide(15), 0.05, lifting: true)])
        rig.frame([])
        #expect(has(rig.events, .bottomFlick(.right)))
        #expect(!anyTap(rig.events))
    }
}
