import Foundation
import Testing

@testable import EdgewiseCore

@Suite struct CalibrationPlanTests {
    @Test func theFullPlanRunsInOrder() {
        #expect(
            CalibrationStep.plan(for: Settings())
                == [.rightEdge, .leftEdge, .bottomTaps, .bottomFlicks, .topScrub, .cornerTaps, .pointer, .typing])
    }

    @Test func anEdgeSetOffLeavesItsStepOut() {
        var settings = Settings()
        settings.edges.left = .off
        #expect(!CalibrationStep.plan(for: settings).contains(.leftEdge))
        #expect(CalibrationStep.plan(for: settings).contains(.rightEdge))
        settings.edges.right = .off
        #expect(!CalibrationStep.plan(for: settings).contains(.rightEdge))
    }

    @Test func aTopModeOffLeavesTheTopStepOut() {
        var settings = Settings()
        settings.top.mode = .off
        #expect(!CalibrationStep.plan(for: settings).contains(.topScrub))
        settings.top.mode = .tabs
        #expect(CalibrationStep.plan(for: settings).contains(.topScrub))
    }

    @Test func cornersOffLeavesTheCornerStepOut() {
        var settings = Settings()
        settings.corners.enabled = false
        #expect(!CalibrationStep.plan(for: settings).contains(.cornerTaps))
    }

    @Test func tapsAndFlicksOffLeaveTheirStepsOut() {
        var settings = Settings()
        settings.bottom.taps = false
        #expect(!CalibrationStep.plan(for: settings).contains(.bottomTaps))
        settings.bottom.flicks = false
        #expect(!CalibrationStep.plan(for: settings).contains(.bottomFlicks))
        #expect(CalibrationStep.plan(for: settings).suffix(2) == [.pointer, .typing])
    }

    @Test func targetsComeInTheOrderAndCountsTheContractSays() {
        let settings = Settings()
        #expect(CalibrationStep.rightEdge.targets(for: settings) == Array(repeating: .edgeSlide(.right), count: 6))
        #expect(CalibrationStep.leftEdge.targets(for: settings) == Array(repeating: .edgeSlide(.left), count: 6))
        let taps = CalibrationStep.bottomTaps.targets(for: settings)
        #expect(taps.count == 9)
        #expect(taps.prefix(3).allSatisfy { $0 == .bottomTap(.left) })
        #expect(taps.dropFirst(3).prefix(3).allSatisfy { $0 == .bottomTap(.middle) })
        #expect(taps.suffix(3).allSatisfy { $0 == .bottomTap(.right) })
        let flicks = CalibrationStep.bottomFlicks.targets(for: settings)
        #expect(flicks == Array(repeating: .bottomFlick(.right), count: 3) + Array(repeating: .bottomFlick(.left), count: 3))
        #expect(CalibrationStep.topScrub.targets(for: settings) == Array(repeating: .topScrub, count: 4))
        #expect(
            CalibrationStep.cornerTaps.targets(for: settings)
                == [.cornerDoubleTap(.topLeft), .cornerDoubleTap(.topLeft), .cornerDoubleTap(.topRight),
                    .cornerDoubleTap(.topRight)])
        #expect(CalibrationStep.pointer.targets(for: settings).isEmpty)
        #expect(CalibrationStep.typing.targets(for: settings).isEmpty)
    }
}

@Suite struct CalibrationSessionTests {
    private func session(_ steps: [CalibrationStep], settings: Settings = Settings()) -> CalibrationSession {
        CalibrationSession(settings: settings, surface: .macBookPro14, steps: steps)
    }

    // MARK: One hit and one miss per gesture kind

    @Test func anEdgeSlideIsAHitAndAdvancesTheTarget() {
        var s = session([.rightEdge])
        var hand = CalibrationTestHand()
        hand.slide(.right, millimetresFromEdge: 4)
        let attempts = hand.feed(&s)
        #expect(attempts.count == 1)
        #expect(attempts[0].outcome == .hit)
        #expect(attempts[0].target == .edgeSlide(.right))
        #expect(attempts[0].step == .rightEdge)
        #expect(s.targetIndex == 1)
        #expect(s.targetCount == 6)
        #expect(s.attempts.count == 1)
    }

    @Test func anEdgeSlideThatStartedTooFarInIsAMissWithItsReason() {
        var s = session([.rightEdge])
        var hand = CalibrationTestHand()
        hand.slide(.right, millimetresFromEdge: 30)
        let attempts = hand.feed(&s)
        #expect(attempts.count == 1)
        #expect(attempts[0].outcome == .missed(reason: "Started too far from the edge"))
        // A miss is data too: the target moves on.
        #expect(s.targetIndex == 1)
    }

    @Test func aTouchThatBarelyMovedIsAMissedEdgeAttempt() {
        var s = session([.rightEdge])
        var hand = CalibrationTestHand()
        hand.touch(CalibrationTestHand.rest(0.97, 0.4, milliseconds: 160))
        hand.idle(200)
        let attempts = hand.feed(&s)
        #expect(attempts.count == 1)
        #expect(attempts[0].outcome == .missed(reason: "Moved too little"))
    }

    @Test func aTouchOutsideTheStepsSideIsNotAnAttempt() {
        var s = session([.rightEdge])
        var hand = CalibrationTestHand()
        hand.slide(.left, millimetresFromEdge: 4)
        hand.touch(CalibrationTestHand.rest(0.5, 0.5, milliseconds: 200))
        #expect(hand.feed(&s).filter { $0.target != nil }.isEmpty)
        #expect(s.targetIndex == 0)
    }

    @Test func strayVeryShortTouchesAreIgnored() {
        var s = session([.rightEdge])
        var hand = CalibrationTestHand()
        hand.touch(CalibrationTestHand.rest(0.97, 0.4, milliseconds: 24))
        hand.idle(100)
        #expect(hand.feed(&s).isEmpty)
        #expect(s.targetIndex == 0)
    }

    @Test func aTapInTheRightZoneIsAHitAndInTheWrongOneAFalseTrigger() {
        var s = session([.bottomTaps])
        var hand = CalibrationTestHand()
        hand.tap(x: 0.1)
        hand.tap(x: 0.5)
        let attempts = hand.feed(&s)
        #expect(attempts.map(\.outcome) == [.hit, .falseTrigger("Bottom tap (middle)")])
        #expect(attempts[0].target == .bottomTap(.left))
        #expect(attempts[1].target == .bottomTap(.left))
        #expect(s.targetIndex == 2)
    }

    @Test func aSlowTapIsAMissThatSaysSo() {
        var s = session([.bottomTaps])
        var hand = CalibrationTestHand()
        hand.tap(x: 0.1, milliseconds: 400)
        let attempts = hand.feed(&s)
        #expect(attempts.map(\.outcome) == [.missed(reason: "Too slow for a tap")])
    }

    @Test func aTapAboveTheStripSaysWhere() {
        var s = session([.bottomTaps])
        var hand = CalibrationTestHand()
        hand.tap(x: 0.1, y: 0.4)
        #expect(hand.feed(&s).map(\.outcome) == [.missed(reason: "Landed above the bottom strip")])
    }

    @Test func aFlickInTheAskedDirectionIsAHit() {
        var s = session([.bottomFlicks])
        var hand = CalibrationTestHand()
        hand.flick(from: 0.3, to: 0.6)
        hand.flick(from: 0.6, to: 0.3)
        let attempts = hand.feed(&s)
        #expect(attempts[0].outcome == .hit)
        #expect(attempts[0].target == .bottomFlick(.right))
        // The second flick went left although right was asked: a different gesture fired.
        #expect(attempts[1].outcome == .falseTrigger("Bottom flick (left)"))
    }

    @Test func aFlickThatSlowedDownIsAMissWithItsReason() {
        var s = session([.bottomFlicks])
        var hand = CalibrationTestHand()
        let path = [(0.3, 0.05)] + CalibrationTestHand.line(from: (0.3, 0.05), to: (0.6, 0.05), steps: 20)
        hand.touch(path + Array(repeating: (0.6, 0.05), count: 8))
        hand.idle(400)
        #expect(hand.feed(&s).map(\.outcome) == [.missed(reason: "Slowed down before lifting")])
    }

    @Test func aRestedThenSlidTopTouchIsAHitAndAHurriedOneAMiss() {
        var s = session([.topScrub])
        var hand = CalibrationTestHand()
        hand.scrub()
        hand.touch(CalibrationTestHand.line(from: (0.4, 0.95), to: (0.55, 0.95), steps: 6))
        hand.idle(300)
        let attempts = hand.feed(&s)
        #expect(attempts.map(\.outcome) == [.hit, .missed(reason: "Moved before resting")])
    }

    @Test func aTopTouchFarFromTheTopSaysSo() {
        var s = session([.topScrub])
        var hand = CalibrationTestHand()
        hand.scrub(y: 0.5)
        #expect(hand.feed(&s).map(\.outcome) == [.missed(reason: "Landed too far from the top edge")])
    }

    @Test func twoQuickCornerTapsAreOneHitAndALoneTapIsAMiss() {
        var s = session([.cornerTaps])
        var hand = CalibrationTestHand()
        hand.cornerTap(x: 0.03)
        hand.cornerTap(x: 0.03)
        hand.idle(1000)
        hand.cornerTap(x: 0.03)
        hand.idle(1000)
        let attempts = hand.feed(&s)
        #expect(attempts.map(\.outcome) == [.hit, .missed(reason: "Only one tap, a double tap needs two")])
        #expect(attempts[0].target == .cornerDoubleTap(.topLeft))
        #expect(s.targetIndex == 2)
    }

    @Test func aGestureInANegativeStepIsAFalseTrigger() {
        var s = session([.pointer])
        var hand = CalibrationTestHand()
        hand.slide(.right, millimetresFromEdge: 4)
        let attempts = hand.feed(&s)
        #expect(attempts.count == 1)
        #expect(attempts[0].outcome == .falseTrigger("Volume slide"))
        #expect(attempts[0].target == nil)
        #expect(s.target == nil)
    }

    @Test func aBrightnessEdgeIsNamedByItsAction() {
        var s = session([.pointer])
        var hand = CalibrationTestHand()
        hand.slide(.left, millimetresFromEdge: 4)
        #expect(hand.feed(&s).map(\.outcome) == [.falseTrigger("Brightness slide")])
    }

    // MARK: Flow

    @Test func theNextStepWaitsOutThePauseAndPauseFramesBelongToNoStep() {
        var s = session([.rightEdge, .leftEdge])
        var hand = CalibrationTestHand()
        for _ in 0..<6 { hand.slide(.right, millimetresFromEdge: 4) }
        let attempts = hand.feed(&s)
        #expect(attempts.count == 6)
        #expect(s.stepIndex == 0)
        #expect(s.target == nil)
        let last = attempts[5].time
        _ = s.feed(Frame(time: last + 300, contacts: []))
        _ = s.feed(Frame(time: last + CalibrationSessionCore.stepPause - 1, contacts: []))
        #expect(s.stepIndex == 0)
        _ = s.feed(Frame(time: last + CalibrationSessionCore.stepPause, contacts: []))
        #expect(s.stepIndex == 1)
        #expect(s.step == .leftEdge)
        #expect(s.target == .edgeSlide(.left))
        let labels = s.recording().frames.suffix(3).map(\.step)
        #expect(labels == ["pause", "pause", "leftEdge"])
    }

    @Test func theLastStepFinishesTheSessionAtOnce() {
        var s = session([.rightEdge])
        var hand = CalibrationTestHand()
        for _ in 0..<6 { hand.slide(.right, millimetresFromEdge: 4) }
        hand.feed(&s)
        #expect(s.isFinished)
        #expect(s.step == nil)
        #expect(s.feed(Frame(time: 1e6, contacts: [])).isEmpty)
    }

    @Test func aTimedStepEndsAfterItsDurationOnTheFrameClock() {
        var s = session([.pointer, .rightEdge])
        #expect(s.secondsLeft == 20)
        _ = s.feed(Frame(time: 5000, contacts: []))
        _ = s.feed(Frame(time: 10000, contacts: []))
        #expect(s.secondsLeft == 15)
        _ = s.feed(Frame(time: 24999, contacts: []))
        #expect(s.stepIndex == 0)
        // 20 s after the first frame (5000): the step is over; its pause runs 600 ms.
        _ = s.feed(Frame(time: 25000, contacts: []))
        #expect(s.stepIndex == 0)
        _ = s.feed(Frame(time: 25599, contacts: []))
        #expect(s.stepIndex == 0)
        _ = s.feed(Frame(time: 25600, contacts: []))
        #expect(s.stepIndex == 1)
        #expect(s.secondsLeft == nil)
        #expect(s.recording().frames.map(\.step) == ["pointer", "pointer", "pointer", "pause", "pause", "rightEdge"])
    }

    @Test func redoThrowsAwayTheStepsFramesAndAttempts() {
        var s = session([.rightEdge, .leftEdge])
        var hand = CalibrationTestHand()
        hand.slide(.right, millimetresFromEdge: 4)
        hand.slide(.right, millimetresFromEdge: 30)
        hand.feed(&s)
        #expect(s.attempts.count == 2)
        #expect(!s.recording().frames.isEmpty)
        s.redoStep()
        #expect(s.attempts.isEmpty)
        #expect(s.targetIndex == 0)
        #expect(s.stepIndex == 0)
        #expect(s.recording().frames.isEmpty)
        var again = CalibrationTestHand()
        again.time = 50_000
        again.slide(.right, millimetresFromEdge: 4)
        again.feed(&s)
        #expect(s.attempts.map(\.outcome) == [.hit])
        #expect(Set(s.recording().frames.map(\.step)) == ["rightEdge"])
    }

    @Test func redoKeepsTheEarlierStepsRecorded() {
        var s = session([.rightEdge, .leftEdge])
        var hand = CalibrationTestHand()
        for _ in 0..<6 { hand.slide(.right, millimetresFromEdge: 4) }
        hand.feed(&s)
        let kept = s.recording().frames.count
        _ = s.feed(Frame(time: hand.time + 1000, contacts: []))
        #expect(s.stepIndex == 1)
        _ = s.feed(Frame(time: hand.time + 1100, contacts: []))
        s.redoStep()
        #expect(s.stepIndex == 1)
        // The right edge frames and the pause frames before the left step stay.
        #expect(s.recording().frames.filter { $0.step == "rightEdge" }.count > 0)
        #expect(s.recording().frames.filter { $0.step == "leftEdge" }.isEmpty)
        #expect(s.recording().frames.count >= kept)
    }

    @Test func skipLeavesTheStepAsItIsAndMovesOn() {
        var s = session([.rightEdge, .leftEdge])
        var hand = CalibrationTestHand()
        hand.slide(.right, millimetresFromEdge: 4)
        hand.feed(&s)
        let frames = s.recording().frames.count
        s.skipStep()
        #expect(s.stepIndex == 1)
        #expect(s.target == .edgeSlide(.left))
        #expect(s.attempts.isEmpty)
        #expect(s.recording().frames.count == frames)
        s.skipStep()
        #expect(s.isFinished)
        s.skipStep()
        #expect(s.stepIndex == 2)
    }

    @Test func theActiveContactIsTheOneASlideFollows() {
        var s = session([.rightEdge])
        #expect(s.activeContactID == nil)
        let x = 1 - CalibrationTestHand.wide(4)
        var time = 0.0
        for y in stride(from: 0.3, through: 0.6, by: 0.02) {
            _ = s.feed(Frame(time: time, contacts: [Contact(id: 7, x: x, y: y, size: 0.8)]))
            time += 8
        }
        #expect(s.activeContactID == 7)
        _ = s.feed(Frame(time: time, contacts: [Contact(id: 7, x: x, y: 0.6, size: 0.8, lifting: true)]))
        _ = s.feed(Frame(time: time + 8, contacts: []))
        #expect(s.activeContactID == nil)
    }

    @Test func aFingerHeldInTheBottomStripIsActiveWhileItLooksLikeATap() {
        var s = session([.bottomTaps])
        _ = s.feed(Frame(time: 0, contacts: [Contact(id: 3, x: 0.1, y: 0.05, size: 0.8)]))
        _ = s.feed(Frame(time: 8, contacts: [Contact(id: 3, x: 0.1, y: 0.05, size: 0.8)]))
        #expect(s.activeContactID == 3)
    }

    // MARK: Recording

    @Test func theRecordingRoundTripsAndReplays() {
        var s = session([.rightEdge, .pointer])
        var hand = CalibrationTestHand()
        hand.touch(
            CalibrationTestHand.rest(0.97, 0.3, milliseconds: 16)
                + CalibrationTestHand.line(from: (0.97, 0.3), to: (0.97, 0.65), steps: 20),
            size: 0.83, elongation: 1.37, sinceKey: 1234.5)
        hand.idle(300)
        hand.feed(&s)
        let recording = s.recording()
        #expect(recording.devices.count == 1)
        #expect(recording.devices[0].builtIn)
        #expect(recording.devices[0].widthMillimetres == 124.8)
        #expect(!recording.frames.isEmpty)
        let text = recording.serialized()
        let read = Recording(text: text)
        #expect(read == recording)
        #expect(read.serialized() == text)
        #expect(read.skippedLines == 0)
        #expect(read.steps().first?.name == "rightEdge")
        // The same frames through the pipeline fire the same slide.
        var pipeline = GesturePipeline(configuration: GestureConfiguration(), surface: read.primaryDevice!.surface)
        let events = read.frames.flatMap { pipeline.feed($0.frame) }
        #expect(events.contains(.edge(.began(.right))))
    }

    @Test func aSessionIsDeterministic() {
        var hand = CalibrationTestHand()
        hand.slide(.right, millimetresFromEdge: 4)
        hand.slide(.right, millimetresFromEdge: 30)
        var a = session([.rightEdge])
        var b = session([.rightEdge])
        #expect(hand.feed(&a) == hand.feed(&b))
        #expect(a.recording() == b.recording())
    }
}
