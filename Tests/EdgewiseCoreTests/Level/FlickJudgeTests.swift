import Testing

@testable import EdgewiseCore

private let top = 600.0
private let floor = 5.0

/// A quick flick: 16 mm (0.208 pad heights) in 80 ms, still moving 8 ms before the lift.
private func quick(
    travel: Double = 0.208, speed: Double = 2.5, lift: Double = 1080, start: Double = 300, last: Double = 1072
) -> FlickStroke {
    FlickStroke(travel: travel, firstMove: 1000, lastMove: last, fingerSpeed: speed, liftTime: lift, startNits: start)
}

@Suite struct FlickJudgeTests {
    @Test func aQuickShortStrokeGoesToTheNextStop() {
        let verdict = FlickJudge.judge(quick(), previous: nil, floor: floor, top: top, peak: nil)
        guard case .stop(let nits, let memory) = verdict else { Issue.record("expected a stop, got \(String(describing: verdict))"); return }
        #expect(nits == 400)
        #expect(memory == FlickMemory(from: 300, stop: 400, direction: 1, time: 1080))
    }

    @Test func aFlickDownGoesToThePreviousStop() {
        let verdict = FlickJudge.judge(quick(travel: -0.208, start: 300), previous: nil, floor: floor, top: top, peak: nil)
        guard case .stop(let nits, _) = verdict else { Issue.record("expected a stop"); return }
        #expect(nits == 200)
    }

    @Test func aSlowFingerAtTheLiftIsNotAFlick() {
        let verdict = FlickJudge.judge(
            quick(speed: BoostDrive.captureSpeed - 0.01), previous: nil, floor: floor, top: top, peak: nil)
        #expect(verdict == .rejected(.stoppedBeforeLifting, nearMiss: true))
    }

    @Test func aFingerThatStoppedBeforeLiftingIsNotAFlick() {
        let verdict = FlickJudge.judge(quick(last: 1080 - 31), previous: nil, floor: floor, top: top, peak: nil)
        #expect(verdict == .rejected(.stoppedBeforeLifting, nearMiss: true))
        let edge = FlickJudge.judge(quick(last: 1080 - 30), previous: nil, floor: floor, top: top, peak: nil)
        if case .stop = edge {} else { Issue.record("a gap of exactly 30 ms is still a flick") }
    }

    @Test func aLongTimeIsSlow() {
        let verdict = FlickJudge.judge(quick(lift: 1000 + FlickHold.milliseconds + 1), previous: nil, floor: floor, top: top, peak: nil)
        #expect(verdict == .rejected(.slow, nearMiss: true))
        let farOff = FlickJudge.judge(quick(lift: 1500, last: 1495), previous: nil, floor: floor, top: top, peak: nil)
        #expect(farOff == .rejected(.slow, nearMiss: false))
    }

    @Test func aLongStrokeIsNotAFlick() {
        // 0.2 pad heights in 150 ms is past the 0.16 limit for that time.
        let verdict = FlickJudge.judge(quick(travel: 0.2, lift: 1150, last: 1145), previous: nil, floor: floor, top: top, peak: nil)
        #expect(verdict == .rejected(.long, nearMiss: true))
        // The same length in 100 ms is inside the quick limit.
        let quickOne = FlickJudge.judge(quick(travel: 0.2, lift: 1100, last: 1095), previous: nil, floor: floor, top: top, peak: nil)
        if case .stop = quickOne {} else { Issue.record("0.2 in 100 ms is a quick flick") }
    }

    @Test func aStrokeWithoutMovesIsNothing() {
        #expect(FlickJudge.judge(quick(travel: 0), previous: nil, floor: floor, top: top, peak: nil) == nil)
        var stroke = quick()
        stroke.firstMove = nil
        #expect(FlickJudge.judge(stroke, previous: nil, floor: floor, top: top, peak: nil) == nil)
    }

    @Test func noStopPastTheEnd() {
        let verdict = FlickJudge.judge(quick(start: 600), previous: nil, floor: floor, top: top, peak: nil)
        #expect(verdict == .noStopThatWay)
    }

    @Test func aSecondFlickGoesOnFromTheFirstStopWhileTheLightStillGlides() {
        let first = FlickMemory(from: 100, stop: 200, direction: 1, time: 1000)
        // The panel reads 140 on its way to 200; the next flick up goes on to 400, not back to 200.
        let again = FlickJudge.judge(quick(lift: 1080, start: 140, last: 1072), previous: first, floor: floor, top: top, peak: nil)
        guard case .stop(let nits, let memory) = again else { Issue.record("expected a stop"); return }
        #expect(nits == 400)
        #expect(memory.from == 200)
    }

    @Test func theMemoryIsForgottenAfterAWhileOrTheOtherWay() {
        // Lifts at 1080. A flick 1080 ms earlier is remembered: from 140 it goes on from 200.
        let recent = FlickMemory(from: 100, stop: 200, direction: 1, time: 0)
        guard case .stop(let followed, _) = FlickJudge.judge(quick(start: 140), previous: recent, floor: floor, top: top, peak: nil)
        else { Issue.record("expected a stop"); return }
        #expect(followed == 400)
        let old = FlickMemory(from: 100, stop: 200, direction: 1, time: 1080 - 1501)
        guard case .stop(let fresh, _) = FlickJudge.judge(quick(start: 140), previous: old, floor: floor, top: top, peak: nil)
        else { Issue.record("expected a stop"); return }
        #expect(fresh == 200)
        let other = FlickMemory(from: 100, stop: 200, direction: -1, time: 900)
        guard case .stop(let plain, _) = FlickJudge.judge(quick(start: 140), previous: other, floor: floor, top: top, peak: nil)
        else { Issue.record("expected a stop"); return }
        #expect(plain == 200)
        let elsewhere = FlickMemory(from: 100, stop: 200, direction: 1, time: 900)
        guard case .stop(let apart, _) = FlickJudge.judge(quick(start: 300), previous: elsewhere, floor: floor, top: top, peak: nil)
        else { Issue.record("expected a stop"); return }
        #expect(apart == 400)  // 300 is outside the remembered 100...200 stretch: starts afresh
    }

    @Test func aFlickUpAtTheTopGoesIntoTheBoostOnlyWhenAllowed() {
        guard case .stop(let boosted, _) = FlickJudge.judge(quick(start: 600), previous: nil, floor: floor, top: top, peak: 1600)
        else { Issue.record("expected a stop"); return }
        #expect(boosted == 800)
    }
}

@Suite struct HoldReleaseTests {
    @Test func aHeldStrokePastAFlicksTimeIsOverdue() {
        #expect(FlickHold.isOverdue(holding: true, firstMove: 1000, time: 1000 + FlickHold.milliseconds + 1))
        #expect(!FlickHold.isOverdue(holding: true, firstMove: 1000, time: 1000 + FlickHold.milliseconds))
    }

    @Test func onlyAHeldStrokeWithAFirstMoveCanBeOverdue() {
        #expect(!FlickHold.isOverdue(holding: false, firstMove: 0, time: 5000))
        #expect(!FlickHold.isOverdue(holding: true, firstMove: nil, time: 5000))
    }
}
