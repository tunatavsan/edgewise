import Foundation
import Testing

@testable import EdgewiseCore

/// Drives a pipeline with frames 8 ms apart and keeps what came out.
struct Rig {
    var pipeline: GesturePipeline
    var time = 1000.0
    var events: [GestureEvent] = []
    var step = 8.0

    /// The top edge defaults to a strip (the app switcher): the scrub tests slide sideways. Window placement, the
    /// app's default, aims instead; `PlacementAimTests` pass it in.
    init(_ configuration: GestureConfiguration = .strip) {
        pipeline = GesturePipeline(configuration: configuration, surface: .macBookPro14)
    }

    @discardableResult
    mutating func frame(
        _ contacts: [Contact], button: Bool = false, sinceKey: Double = .infinity, advance: Double? = nil
    ) -> [GestureEvent] {
        let out = pipeline.feed(Frame(time: time, contacts: contacts, buttonDown: button, sinceKeyPress: sinceKey))
        events += out
        time += advance ?? step
        return out
    }

    /// One finger along `points`, then a lifting frame and an empty one.
    mutating func touch(
        _ points: [(Double, Double)], id: Int = 1, extra: [Contact] = [], button: Bool = false,
        sinceKey: Double = .infinity, size: Double = 0.8
    ) {
        for (x, y) in points {
            frame([Contact(id: id, x: x, y: y, size: size)] + extra, button: button, sinceKey: sinceKey)
        }
        let last = points.last ?? (0.5, 0.5)
        frame([Contact(id: id, x: last.0, y: last.1, size: size, lifting: true)] + extra, button: button, sinceKey: sinceKey)
        frame(extra, sinceKey: sinceKey)
    }

    mutating func wait(_ milliseconds: Double) { time += milliseconds }

    mutating func drain() -> [GestureVerdict] { pipeline.drainVerdicts() }
}

func rest(_ x: Double, _ y: Double, milliseconds: Double) -> [(Double, Double)] {
    Array(repeating: (x, y), count: Int(milliseconds / 8))
}

func stroke(from: (Double, Double), to: (Double, Double), steps: Int) -> [(Double, Double)] {
    (1...steps).map { i in
        let f = Double(i) / Double(steps)
        return (from.0 + (to.0 - from.0) * f, from.1 + (to.1 - from.1) * f)
    }
}

/// Millimetres on the 14-inch pad as shares of its width and height.
extension GestureConfiguration {
    /// The top edge as a strip that slides sideways in steps.
    static var strip: GestureConfiguration {
        var configuration = GestureConfiguration()
        configuration.top.mode = .appSwitcher
        return configuration
    }
}

func wide(_ millimetres: Double) -> Double { millimetres / 124.8 }
func high(_ millimetres: Double) -> Double { millimetres / 76.8 }

@Suite struct EdgeThroughPipelineTests {
    @Test func anEdgeSlideComesOutAsEdgeEvents() {
        var rig = Rig()
        rig.touch(rest(0.03, 0.4, milliseconds: 16) + stroke(from: (0.03, 0.4), to: (0.03, 0.7), steps: 20))
        #expect(rig.events.contains(.edge(.began(.left))))
        #expect(rig.events.contains(.edge(.ended(.left))))
        #expect(rig.pipeline.isIdle)
    }

    @Test func anEdgeSetOffRecognisesNothing() {
        var configuration = GestureConfiguration()
        configuration.leftEdge = false
        var rig = Rig(configuration)
        rig.touch(rest(0.03, 0.4, milliseconds: 16) + stroke(from: (0.03, 0.4), to: (0.03, 0.7), steps: 20))
        #expect(rig.events.isEmpty)
        #expect(rig.drain().isEmpty)
        // The other edge still works.
        rig.touch(rest(0.97, 0.4, milliseconds: 16) + stroke(from: (0.97, 0.4), to: (0.97, 0.7), steps: 20))
        #expect(rig.events.contains(.edge(.began(.right))))
    }

    @Test func aSlideLeavesAnAcceptedVerdictWithNumbers() {
        var rig = Rig()
        rig.touch(rest(0.03, 0.4, milliseconds: 16) + stroke(from: (0.03, 0.4), to: (0.03, 0.7), steps: 20))
        let verdicts = rig.drain().filter { $0.kind == .edgeSlide }
        #expect(verdicts.count == 1)
        #expect(verdicts[0].accepted)
        #expect(verdicts[0].label == "left")
        #expect(verdicts[0].numbers["startX"] == 0.03)
        #expect(verdicts[0].numbers["travelMillimetres"] != nil)
    }

    @Test func aSlideNeverMakesATapOrAFlick() {
        var rig = Rig()
        // Low on the left edge: inside the strip and the flick zone, and an edge slide.
        rig.touch(rest(0.03, 0.05, milliseconds: 16) + stroke(from: (0.03, 0.05), to: (0.03, 0.5), steps: 30))
        #expect(rig.events.contains(.edge(.began(.left))))
        #expect(!rig.events.contains { if case .bottomTap = $0 { true } else { false } })
        #expect(!rig.events.contains { if case .bottomFlick = $0 { true } else { false } })
    }

    @Test func claimedContactIsTheSlidesContact() {
        var rig = Rig()
        for (x, y) in rest(0.03, 0.4, milliseconds: 16) + stroke(from: (0.03, 0.4), to: (0.03, 0.6), steps: 10) {
            rig.frame([Contact(id: 7, x: x, y: y, size: 0.8)])
        }
        #expect(rig.pipeline.claimedContactID == 7)
        #expect(rig.pipeline.activationLead > 0)
        _ = rig.pipeline.reset()
        #expect(rig.pipeline.claimedContactID == nil)
    }
}

@Suite struct BottomZoneTests {
    private func taps(_ rig: Rig) -> [BottomZone] {
        rig.events.compactMap { if case .bottomTap(let zone) = $0 { zone } else { nil } }
    }

    @Test func tapsPickTheirZone() {
        var rig = Rig()
        for x in [0.2, 0.5, 0.8] {
            rig.touch(rest(x, 0.05, milliseconds: 64))
            rig.wait(500)
        }
        #expect(taps(rig) == [.left, .middle, .right])
    }

    @Test func zoneWidthsFollowTheSettings() {
        var configuration = GestureConfiguration()
        configuration.bottom.middleWidth = 0.6
        var rig = Rig(configuration)
        rig.touch(rest(0.25, 0.05, milliseconds: 64))
        rig.wait(500)
        rig.touch(rest(0.15, 0.05, milliseconds: 64))
        #expect(taps(rig) == [.middle, .left])
    }

    @Test func theStripHeightFollowsTheSettings() {
        var rig = Rig()
        rig.touch(rest(0.5, 0.2, milliseconds: 64))
        #expect(taps(rig).isEmpty)
        var configuration = GestureConfiguration()
        configuration.bottom.stripHeight = 0.25
        var taller = Rig(configuration)
        taller.touch(rest(0.5, 0.2, milliseconds: 64))
        #expect(taps(taller) == [.middle])
    }

    @Test func aTapIsDecidedOnTheFirstLiftingFrameEvenWithItsClick() {
        var rig = Rig()
        for _ in 0..<8 { rig.frame([Contact(id: 1, x: 0.5, y: 0.04, size: 0.8)]) }
        #expect(rig.pipeline.isHoldingBottomTap)
        let out = rig.frame([Contact(id: 1, x: 0.5, y: 0.04, size: 0.8, lifting: true)], button: true)
        #expect(out == [.bottomTap(.middle)])
        #expect(!rig.pipeline.isHoldingBottomTap)
    }

    @Test func tooLongTooFarOrPressedIsNoTap() {
        var rig = Rig()
        rig.touch(rest(0.5, 0.05, milliseconds: 320))
        rig.wait(500)
        rig.touch(rest(0.5, 0.05, milliseconds: 40) + rest(0.5 + wide(3), 0.05, milliseconds: 40))
        rig.wait(500)
        rig.touch(rest(0.5, 0.05, milliseconds: 64), button: true)
        #expect(taps(rig).isEmpty)
        let reasons = rig.drain().filter { $0.kind == .bottomTap }.map(\.reason)
        #expect(reasons == ["slow", "moved", "button"])
    }

    @Test func typingAndCooldownTurnATapDown() {
        var rig = Rig()
        rig.touch(rest(0.5, 0.05, milliseconds: 64), sinceKey: 200)
        #expect(taps(rig).isEmpty)
        rig.wait(1000)
        rig.touch(rest(0.5, 0.05, milliseconds: 64))
        rig.wait(100)
        rig.touch(rest(0.5, 0.05, milliseconds: 64))
        #expect(taps(rig) == [.middle])
        #expect(rig.drain().filter { $0.kind == .bottomTap }.map(\.reason) == ["typing", nil, "cooldown"])
    }

    @Test func aSecondFingerMakesItNoTap() {
        var rig = Rig()
        rig.touch(rest(0.5, 0.05, milliseconds: 64), extra: [Contact(id: 2, x: 0.6, y: 0.5, size: 0.8)])
        #expect(taps(rig).isEmpty)
    }

    @Test func tapsSetOffRecogniseNothing() {
        var configuration = GestureConfiguration()
        configuration.bottom.taps = false
        var rig = Rig(configuration)
        rig.touch(rest(0.5, 0.05, milliseconds: 64))
        #expect(rig.events.isEmpty)
        #expect(!rig.pipeline.isHoldingBottomTap)
    }

    @Test func aFlickFiresInItsZoneAndIsNoTap() {
        var rig = Rig()
        rig.touch(stroke(from: (0.5, 0.1), to: (0.5 + wide(14), 0.1), steps: 12))
        #expect(rig.events == [.bottomFlick(.right)])
        let verdicts = rig.drain().filter { $0.kind != .edgeSlide }
        #expect(verdicts.count == 1)
        #expect(verdicts[0].kind == .bottomFlick && verdicts[0].accepted)
    }

    @Test func aFlickStartingAboveTheStripIsIgnored() {
        var rig = Rig()
        rig.touch(stroke(from: (0.5, 0.35), to: (0.5 + wide(14), 0.35), steps: 12))
        #expect(rig.events.isEmpty)
        var configuration = GestureConfiguration()
        configuration.bottom.stripHeight = 0.4
        var taller = Rig(configuration)
        taller.touch(stroke(from: (0.5, 0.35), to: (0.5 + wide(14), 0.35), steps: 12))
        #expect(taller.events == [.bottomFlick(.right)])
    }

    @Test func aSlowDragAlongTheBottomIsNoFlick() {
        var rig = Rig()
        rig.touch(stroke(from: (0.5, 0.1), to: (0.5 + wide(14), 0.1), steps: 12) + rest(0.5 + wide(14), 0.1, milliseconds: 200))
        #expect(rig.events.isEmpty)
    }
}

@Suite struct TopScrubTests {
    private let top = 0.95

    private func scrubs(_ rig: Rig) -> [ScrubEvent] {
        rig.events.compactMap { if case .scrub(let event) = $0 { event } else { nil } }
    }

    /// Rest `rest` ms at `x`, then slide `millimetres` right in 6 steps, then lift.
    private func scrub(_ rig: inout Rig, held: Double = 240, millimetres: Double = 14, y: Double? = nil, x: Double = 0.5) {
        let y = y ?? top
        rig.touch(rest(x, y, milliseconds: held) + stroke(from: (x, y), to: (x + wide(millimetres), y), steps: 6))
    }

    @Test func aRestedFingerArmsThenSlidesThenCommits() {
        var rig = Rig()
        scrub(&rig)
        let events = scrubs(rig)
        #expect(events.first == .armed)
        #expect(events.contains(.began))
        guard case .moved(let last)? = events.reversed().first(where: { if case .moved = $0 { true } else { false } }) else {
            Issue.record("no moved event")
            return
        }
        // 14 mm in all, minus what the slide had covered when it began.
        #expect(last > 8 && last < 14)
        #expect(events.last == .ended)
        #expect(rig.pipeline.claimedContactID == nil)
    }

    @Test func movedIsPositiveToTheRightAndNegativeToTheLeft() {
        var rig = Rig()
        scrub(&rig, millimetres: -14)
        let moves = scrubs(rig).compactMap { if case .moved(let mm) = $0 { mm } else { nil } }
        #expect(!moves.isEmpty && moves.allSatisfy { $0 < 0 })
    }

    @Test func theFingerIsClaimedWhileScrubbing() {
        var rig = Rig()
        for (x, y) in rest(0.5, top, milliseconds: 240) + stroke(from: (0.5, top), to: (0.5 + wide(8), top), steps: 4) {
            rig.frame([Contact(id: 4, x: x, y: y, size: 0.8)])
        }
        #expect(rig.pipeline.claimedContactID == 4)
    }

    @Test func aFingerMovingBeforeItHasRestedIsAPointerMove() {
        var rig = Rig()
        scrub(&rig, held: 40)
        #expect(scrubs(rig).isEmpty)
        let verdict = rig.drain().first { $0.kind == .topScrub }
        #expect(verdict?.accepted == false)
        #expect(verdict?.reason == "hurried")
    }

    @Test func creepingMoreThanAMillimetreWhileRestingIsAPointerMove() {
        var rig = Rig()
        // 100 ms still, then 2.5 mm of creep, then the rest of the 240 ms and a slide.
        let path =
            rest(0.5, top, milliseconds: 100) + stroke(from: (0.5, top), to: (0.5 + wide(2.5), top), steps: 3)
            + rest(0.5 + wide(2.5), top, milliseconds: 150)
            + stroke(from: (0.5 + wide(2.5), top), to: (0.5 + wide(16), top), steps: 6)
        rig.touch(path)
        #expect(scrubs(rig).isEmpty)
        #expect(rig.drain().first { $0.kind == .topScrub }?.reason == "hurried")
    }

    @Test func aSlideOfTwoMillimetresNeverBeginsButFourDoes() {
        var rig = Rig()
        scrub(&rig, millimetres: 2)
        #expect(!scrubs(rig).contains(.began))
        rig.wait(1000)
        scrub(&rig, millimetres: 4)
        #expect(scrubs(rig).contains(.began))
    }

    @Test func aShortRestIsNotEnough() {
        var rig = Rig()
        scrub(&rig, held: 150)
        #expect(scrubs(rig).isEmpty)
    }

    @Test func liftingWhileOnlyArmedCancels() {
        var rig = Rig()
        rig.touch(rest(0.5, top, milliseconds: 300))
        #expect(scrubs(rig) == [.armed, .cancelled])
    }

    @Test func slidingDownOffTheStripCancels() {
        var rig = Rig()
        rig.touch(rest(0.5, top, milliseconds: 240) + stroke(from: (0.5, top), to: (0.5, top - high(16)), steps: 8))
        #expect(scrubs(rig) == [.armed, .cancelled])
        #expect(rig.drain().first { $0.kind == .topScrub }?.reason == "dropped")
    }

    @Test func aDropAfterBeganCancelsWithoutCommitting() {
        var rig = Rig()
        let path =
            rest(0.5, top, milliseconds: 240) + stroke(from: (0.5, top), to: (0.5 + wide(10), top), steps: 5)
            + stroke(from: (0.5 + wide(10), top), to: (0.5 + wide(10), top - high(16)), steps: 6)
        rig.touch(path)
        let events = scrubs(rig)
        #expect(events.contains(.began))
        #expect(events.last == .cancelled)
        #expect(!events.contains(.ended))
    }

    @Test func aSecondFingerCancels() {
        var rig = Rig()
        for (x, y) in rest(0.5, top, milliseconds: 240) + stroke(from: (0.5, top), to: (0.5 + wide(6), top), steps: 3) {
            rig.frame([Contact(id: 1, x: x, y: y, size: 0.8)])
        }
        rig.frame([Contact(id: 1, x: 0.55, y: top, size: 0.8), Contact(id: 2, x: 0.3, y: 0.7, size: 0.8)])
        #expect(scrubs(rig).last == .cancelled)
    }

    @Test func aThumbRestingLowOnThePadDoesNotCancel() {
        var rig = Rig()
        let thumb = Contact(id: 2, x: 0.3, y: 0.15, size: 0.8)
        // The thumb is already down when the finger lands.
        rig.frame([thumb])
        rig.touch(rest(0.5, top, milliseconds: 240) + stroke(from: (0.5, top), to: (0.5 + wide(14), top), steps: 6), extra: [thumb])
        #expect(scrubs(rig).first == .armed)
        #expect(scrubs(rig).last == .ended)
    }

    @Test func aClickCancels() {
        var rig = Rig()
        for (x, y) in rest(0.5, top, milliseconds: 240) { rig.frame([Contact(id: 1, x: x, y: y, size: 0.8)]) }
        rig.frame([Contact(id: 1, x: 0.5, y: top, size: 0.8)], button: true)
        #expect(scrubs(rig) == [.armed, .cancelled])
    }

    @Test func typingBlocksAScrub() {
        var rig = Rig()
        rig.touch(rest(0.5, top, milliseconds: 240), sinceKey: 300)
        #expect(scrubs(rig).isEmpty)
    }

    @Test func landingBelowTheBandIsNoScrub() {
        var rig = Rig()
        scrub(&rig, y: 1 - high(20))
        #expect(scrubs(rig).isEmpty)
        var configuration = GestureConfiguration()
        configuration.top.band = 0.3
        var deeper = Rig(configuration)
        scrub(&deeper, y: 1 - high(20))
        #expect(scrubs(deeper).contains(.began))
    }

    @Test func theRestTimeFollowsTheSettings() {
        var configuration = GestureConfiguration()
        configuration.top.restMilliseconds = 400
        var rig = Rig(configuration)
        scrub(&rig, held: 240)
        #expect(scrubs(rig).isEmpty)
    }

    @Test func modeOffRecognisesNothing() {
        var configuration = GestureConfiguration()
        configuration.top.mode = .off
        var rig = Rig(configuration)
        scrub(&rig)
        #expect(scrubs(rig).isEmpty)
        #expect(rig.drain().allSatisfy { $0.kind != .topScrub })
    }

    @Test func aCornerLandingMayScrubAndTheEdgeLetsGo() {
        var rig = Rig()
        scrub(&rig, y: 0.97, x: 0.04)
        #expect(scrubs(rig).contains(.began))
        #expect(!rig.events.contains { if case .edge(.began) = $0 { true } else { false } })
    }

    @Test func aBentStrokeNeverBegins() {
        var rig = Rig()
        rig.touch(rest(0.5, top, milliseconds: 240) + stroke(from: (0.5, top), to: (0.5 + wide(4), top - high(5)), steps: 6))
        #expect(!scrubs(rig).contains(.began))
    }

    @Test func resetCancelsAnArmedScrub() {
        var rig = Rig()
        for (x, y) in rest(0.5, top, milliseconds: 240) { rig.frame([Contact(id: 1, x: x, y: y, size: 0.8)]) }
        #expect(rig.pipeline.reset() == [.scrub(.cancelled)])
        #expect(rig.pipeline.isIdle)
    }
}

@Suite struct CornerDoubleTapTests {
    private func doubles(_ rig: Rig) -> [Corner] {
        rig.events.compactMap { if case .cornerDoubleTap(let corner) = $0 { corner } else { nil } }
    }

    private func tap(_ rig: inout Rig, x: Double = 0.97, y: Double = 0.96, milliseconds: Double = 64) {
        rig.touch(rest(x, y, milliseconds: milliseconds))
    }

    @Test func twoQuickTapsInACornerFireOnTheSecondLift() {
        var rig = Rig()
        tap(&rig)
        #expect(doubles(rig).isEmpty)
        rig.wait(100)
        tap(&rig)
        #expect(doubles(rig) == [.topRight])
        rig.wait(100)
        tap(&rig)
        #expect(doubles(rig) == [.topRight])
    }

    @Test func theLeftCornerToo() {
        var rig = Rig()
        tap(&rig, x: 0.03)
        rig.wait(100)
        tap(&rig, x: 0.04)
        #expect(doubles(rig) == [.topLeft])
    }

    @Test func aSingleTapDoesNothing() {
        var rig = Rig()
        tap(&rig)
        #expect(rig.events.isEmpty)
        let verdict = rig.drain().first { $0.kind == .cornerTap }
        #expect(verdict?.accepted == false)
        #expect(verdict?.reason == "single")
    }

    @Test func aSecondTapThatComesTooLateDoesNothing() {
        var rig = Rig()
        tap(&rig)
        rig.wait(500)
        tap(&rig)
        #expect(doubles(rig).isEmpty)
        // It was a first tap in its own right.
        rig.wait(100)
        tap(&rig)
        #expect(doubles(rig) == [.topRight])
    }

    @Test func theWindowFollowsTheSettings() {
        var configuration = GestureConfiguration()
        configuration.corners.doubleTapMilliseconds = 600
        var rig = Rig(configuration)
        tap(&rig)
        rig.wait(450)
        tap(&rig)
        #expect(doubles(rig) == [.topRight])
    }

    @Test func tapsInDifferentCornersDoNotPair() {
        var rig = Rig()
        tap(&rig, x: 0.03)
        rig.wait(100)
        tap(&rig, x: 0.97)
        #expect(doubles(rig).isEmpty)
    }

    @Test func aTapOutsideTheSquareIsNoCornerTap() {
        var rig = Rig()
        // 20 mm from the side: outside the 14 mm square.
        tap(&rig, x: wide(20), y: 0.96)
        rig.wait(100)
        tap(&rig, x: wide(20), y: 0.96)
        #expect(doubles(rig).isEmpty)
        // 20 mm down: outside it too.
        tap(&rig, x: 0.97, y: 1 - high(20))
        rig.wait(100)
        tap(&rig, x: 0.97, y: 1 - high(20))
        #expect(doubles(rig).isEmpty)
    }

    @Test func theSquareFollowsTheSettings() {
        var configuration = GestureConfiguration()
        configuration.corners.sizeMillimetres = 25
        var rig = Rig(configuration)
        tap(&rig, x: 1 - wide(20), y: 0.96)
        rig.wait(100)
        tap(&rig, x: 1 - wide(20), y: 0.96)
        #expect(doubles(rig) == [.topRight])
    }

    @Test func slowOrMovingTapsDoNotCount() {
        var rig = Rig()
        tap(&rig, milliseconds: 320)
        rig.wait(50)
        tap(&rig, milliseconds: 320)
        #expect(doubles(rig).isEmpty)
        rig.wait(1000)
        rig.touch(rest(0.97, 0.96, milliseconds: 40) + rest(0.97 - wide(3), 0.96, milliseconds: 40))
        rig.wait(50)
        tap(&rig)
        #expect(doubles(rig).isEmpty)
    }

    @Test func aClickOrTypingOrASecondFingerVoidsATap() {
        var rig = Rig()
        rig.touch(rest(0.97, 0.96, milliseconds: 64), button: true)
        rig.wait(50)
        tap(&rig)
        #expect(doubles(rig).isEmpty)
        rig.wait(1000)
        rig.touch(rest(0.97, 0.96, milliseconds: 64), sinceKey: 100)
        rig.wait(50)
        tap(&rig)
        #expect(doubles(rig).isEmpty)
        rig.wait(1000)
        rig.touch(rest(0.97, 0.96, milliseconds: 64), extra: [Contact(id: 2, x: 0.5, y: 0.5, size: 0.8)])
        rig.wait(50)
        tap(&rig)
        #expect(doubles(rig).isEmpty)
    }

    @Test func aCornerTouchThatBecomesAnEdgeSlideIsNoTap() {
        var rig = Rig()
        tap(&rig)
        rig.wait(50)
        // The second touch lands in the corner and slides down the edge.
        rig.touch(rest(0.99, 0.96, milliseconds: 16) + stroke(from: (0.99, 0.96), to: (0.99, 0.6), steps: 20))
        #expect(rig.events.contains(.edge(.began(.right))))
        #expect(doubles(rig).isEmpty)
    }

    @Test func aCornerTouchThatBecomesAScrubIsNoTap() {
        var rig = Rig()
        tap(&rig, x: 0.5, y: 0.96)
        rig.wait(50)
        rig.touch(rest(0.9, 0.96, milliseconds: 240) + stroke(from: (0.9, 0.96), to: (0.9 - wide(8), 0.96), steps: 4))
        #expect(rig.events.contains(.scrub(.began)))
        #expect(doubles(rig).isEmpty)
    }

    @Test func disabledCornersRecogniseNothing() {
        var configuration = GestureConfiguration()
        configuration.corners.enabled = false
        var rig = Rig(configuration)
        tap(&rig)
        rig.wait(100)
        tap(&rig)
        #expect(doubles(rig).isEmpty)
        #expect(rig.drain().allSatisfy { $0.kind != .cornerTap })
    }
}

@Suite struct ArbitrationTests {
    @Test func oneTouchMakesAtMostOneGesture() {
        var rig = Rig()
        // A stroke through everything: starts in the left strip, flicks right, rises, scrubs nowhere.
        rig.touch(stroke(from: (0.1, 0.1), to: (0.1 + wide(14), 0.1), steps: 12))
        rig.wait(500)
        rig.touch(rest(0.97, 0.06, milliseconds: 64))
        rig.wait(500)
        rig.touch(rest(0.03, 0.4, milliseconds: 16) + stroke(from: (0.03, 0.4), to: (0.03, 0.8), steps: 25))
        let kinds = rig.events.map { event -> String in
            switch event {
            case .edge: "edge"
            case .bottomTap: "tap"
            case .bottomFlick: "flick"
            case .cornerDoubleTap: "corner"
            case .scrub: "scrub"
            }
        }
        #expect(kinds.filter { $0 != "edge" } == ["flick", "tap"])
        #expect(kinds.contains("edge"))
    }

    @Test func aScrubThatBeganHidesItsContactFromTheEdgeRecogniser() {
        var rig = Rig()
        rig.touch(rest(0.05, 0.96, milliseconds: 240) + stroke(from: (0.05, 0.96), to: (0.05 + wide(10), 0.96), steps: 5))
        #expect(rig.events.contains(.scrub(.began)))
        // The edge recogniser may have shown its resting peek, but never a slide, and it turned the touch down.
        #expect(!rig.events.contains { if case .edge(.began) = $0 { true } else { false } })
        let verdicts = rig.drain()
        #expect(verdicts.filter { $0.kind == .edgeSlide && $0.accepted }.isEmpty)
        #expect(verdicts.filter { $0.kind == .topScrub }.count == 1)
    }

    @Test func anEdgeSlideCancelsAnArmedScrubOnItsContact() {
        var rig = Rig()
        // Lands in the top corner strip, rests (armed), then goes straight down the edge.
        rig.touch(rest(0.02, 0.97, milliseconds: 240) + stroke(from: (0.02, 0.97), to: (0.02, 0.6), steps: 20))
        let scrubs = rig.events.compactMap { if case .scrub(let e) = $0 { e } else { nil } }
        #expect(scrubs == [.armed, .cancelled])
        #expect(!scrubs.contains(.began))
    }

    @Test func applyingSettingsEndsWhatIsInFlight() {
        var rig = Rig()
        for (x, y) in rest(0.5, 0.95, milliseconds: 240) { rig.frame([Contact(id: 1, x: x, y: y, size: 0.8)]) }
        let ended = rig.pipeline.apply(GestureConfiguration())
        #expect(ended == [.scrub(.cancelled)])
        #expect(rig.pipeline.isIdle)
    }

    @Test func aLiftingContactStartsNothing() {
        var rig = Rig()
        for _ in 0..<10 { rig.frame([Contact(id: 1, x: 0.5, y: 0.05, size: 0.8, lifting: true)]) }
        #expect(rig.events.isEmpty)
        #expect(rig.drain().isEmpty)
    }

    @Test func everyTouchNearAGestureLeavesAVerdict() {
        var rig = Rig()
        rig.touch(rest(0.5, 0.05, milliseconds: 64))
        rig.wait(500)
        rig.touch(rest(0.5, 0.95, milliseconds: 40) + stroke(from: (0.5, 0.95), to: (0.6, 0.95), steps: 5))
        rig.wait(500)
        rig.touch(rest(0.97, 0.96, milliseconds: 64))
        rig.wait(500)
        rig.touch(rest(0.5, 0.5, milliseconds: 64))
        let kinds = rig.drain().map(\.kind)
        #expect(kinds.filter { $0 == .bottomTap }.count == 1)
        #expect(kinds.filter { $0 == .topScrub }.count == 1)
        #expect(kinds.filter { $0 == .cornerTap }.count == 1)
        #expect(rig.drain().isEmpty)
    }
}
