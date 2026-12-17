import Testing

@testable import EdgewiseCore

/// Builds frames for one finger moving through the given points, 8 ms apart like the real trackpad.
private func slide(
    x: Double, from y0: Double, to y1: Double, steps: Int = 20, start: Double = 0, size: Double = 0.7,
    sinceKey: Double = 5000, button: Bool = false, id: Int = 1
) -> [Frame] {
    (0...steps).map { index in
        let y = y0 + (y1 - y0) * Double(index) / Double(steps)
        return Frame(
            time: start + Double(index) * 8, contacts: [Contact(id: id, x: x, y: y, size: size)], buttonDown: button,
            sinceKeyPress: sinceKey + Double(index) * 8)
    }
}

private func run(_ frames: [Frame], thresholds: GestureThresholds = GestureThresholds()) -> [EdgeEvent] {
    var recognizer = EdgeRecognizer(thresholds: thresholds)
    var events = frames.flatMap { recognizer.feed($0) }
    events += recognizer.feed(Frame(time: (frames.last?.time ?? 0) + 8, contacts: []))
    return events
}

private func began(_ events: [EdgeEvent]) -> Edge? {
    for case .began(let edge) in events { return edge }
    return nil
}

private func travel(_ events: [EdgeEvent]) -> Double {
    events.reduce(0) { sum, event in
        if case .moved(_, let delta) = event { return sum + delta }
        return sum
    }
}

@Suite struct EdgeRecognizerTests {
    @Test func rightEdgeSlideActivatesAndReportsTheWholeTravel() {
        let events = run(slide(x: 0.97, from: 0.3, to: 0.7))
        #expect(began(events) == .right)
        #expect(abs(travel(events) - 0.4) < 1e-9)
        #expect(events.last == .ended(.right))
    }

    @Test func leftEdgeSlideActivates() {
        #expect(began(run(slide(x: 0.02, from: 0.7, to: 0.2))) == .left)
    }

    @Test func touchStartingInTheMiddleNeverActivatesEvenWhenItReachesTheEdge() {
        var frames = slide(x: 0.5, from: 0.5, to: 0.5, steps: 3)
        frames += slide(x: 0.97, from: 0.5, to: 0.9, start: 40)
        #expect(began(run(frames)) == nil)
    }

    @Test func movementBelowTheActivationDistanceDoesNothing() {
        // 1.0 mm on a 76.8 mm surface.
        #expect(began(run(slide(x: 0.97, from: 0.5, to: 0.5 + 1.0 / 76.8))) == nil)
    }

    @Test func aRestingTouchThatStartsMovingLateIsIgnored() {
        var frames = (0...90).map { index in
            Frame(time: Double(index) * 8, contacts: [Contact(id: 1, x: 0.97, y: 0.5, size: 0.7)], sinceKeyPress: 5000)
        }
        frames += slide(x: 0.97, from: 0.5, to: 0.9, start: 740)
        #expect(began(run(frames)) == nil)
    }

    @Test func aPhysicalClickBeforeActivationBlocksTheTouch() {
        #expect(began(run(slide(x: 0.97, from: 0.3, to: 0.7, button: true))) == nil)
    }

    @Test func aPalmSizedContactIsIgnored() {
        #expect(began(run(slide(x: 0.02, from: 0.3, to: 0.7, size: 2.4))) == nil)
    }

    @Test func noSlideStartsRightAfterTyping() {
        #expect(began(run(slide(x: 0.97, from: 0.3, to: 0.7, sinceKey: 300))) == nil)
    }

    @Test func sidewaysDriftBeforeActivationBlocks() {
        let frames = (0...20).map { index in
            Frame(
                time: Double(index) * 8,
                contacts: [Contact(id: 1, x: 0.97 - Double(index) * 0.002, y: 0.5 + Double(index) * 0.0005, size: 0.7)],
                sinceKeyPress: 5000)
        }
        #expect(began(run(frames)) == nil)
    }

    @Test func twoFingersFromTheStartNeverActivate() {
        let frames = (0...20).map { index in
            Frame(
                time: Double(index) * 8,
                contacts: [
                    Contact(id: 1, x: 0.97, y: 0.3 + Double(index) * 0.02, size: 0.7),
                    Contact(id: 2, x: 0.85, y: 0.3 + Double(index) * 0.02, size: 0.7),
                ], sinceKeyPress: 5000)
        }
        #expect(began(run(frames)) == nil)
    }

    @Test func aClickRightAfterActivationRevertsTheSlide() {
        var frames = slide(x: 0.97, from: 0.3, to: 0.36, steps: 6)
        frames.append(
            Frame(time: 56, contacts: [Contact(id: 1, x: 0.97, y: 0.37, size: 0.7)], buttonDown: true,
                  sinceKeyPress: 5000))
        let events = run(frames)
        #expect(began(events) == .right)
        #expect(events.contains(.cancelled(.right, revert: true)))
    }

    @Test func aSecondFingerLateInTheSlideEndsItWithoutReverting() {
        var frames = slide(x: 0.97, from: 0.2, to: 0.8, steps: 60)
        frames.append(
            Frame(
                time: 490,
                contacts: [Contact(id: 1, x: 0.97, y: 0.8, size: 0.7), Contact(id: 2, x: 0.5, y: 0.5, size: 0.7)],
                sinceKeyPress: 5000))
        let events = run(frames)
        #expect(events.contains(.ended(.right)))
        #expect(!events.contains(.cancelled(.right, revert: true)))
    }

    @Test func afterABlockedTouchTheNextCleanSlideWorks() {
        var frames = slide(x: 0.97, from: 0.3, to: 0.7, button: true)
        frames.append(Frame(time: 200, contacts: []))
        frames += slide(x: 0.97, from: 0.3, to: 0.7, start: 300, id: 2)
        #expect(began(run(frames)) == .right)
    }

    @Test func aSecondFingerBeforeActivationBlocks() {
        var frames = slide(x: 0.97, from: 0.5, to: 0.5, steps: 3)
        frames += (0...20).map { index in
            Frame(
                time: 32 + Double(index) * 8,
                contacts: [
                    Contact(id: 1, x: 0.97, y: 0.5 + Double(index) * 0.01, size: 0.7),
                    Contact(id: 2, x: 0.5, y: 0.5, size: 0.7),
                ], sinceKeyPress: 5000)
        }
        #expect(began(run(frames)) == nil)
    }

    @Test func aKeyPressBeforeActivationBlocks() {
        var frames = slide(x: 0.97, from: 0.5, to: 0.5, steps: 3)
        frames.append(Frame(time: 32, contacts: [Contact(id: 1, x: 0.97, y: 0.5, size: 0.7)], sinceKeyPress: 10))
        frames += slide(x: 0.97, from: 0.5, to: 0.9, start: 40)
        #expect(began(run(frames)) == nil)
    }

    @Test func activationJustInsideTheWindowCounts() {
        var frames = (0...73).map { index in
            Frame(time: Double(index) * 8, contacts: [Contact(id: 1, x: 0.97, y: 0.5, size: 0.7)], sinceKeyPress: 5000)
        }
        frames.append(Frame(time: 592, contacts: [Contact(id: 1, x: 0.97, y: 0.53, size: 0.7)], sinceKeyPress: 5000))
        #expect(began(run(frames)) == .right)
    }

    @Test func liftingTheSlidingFingerWhileAnotherStaysEndsTheSlide() {
        var frames = slide(x: 0.97, from: 0.2, to: 0.6)
        frames.append(Frame(time: 400, contacts: [Contact(id: 9, x: 0.5, y: 0.5, size: 0.7)], sinceKeyPress: 5000))
        var recognizer = EdgeRecognizer()
        let events = frames.flatMap { recognizer.feed($0) }
        #expect(events.last == .ended(.right))
        #expect(!recognizer.isIdle)
        _ = recognizer.feed(Frame(time: 410, contacts: []))
        #expect(recognizer.isIdle)
    }
}

// MARK: Proposed: per-contact judgement

/// A contact that stays put for `frames` frames from `start`, alongside whatever else is on the pad.
private func resting(id: Int, x: Double, y: Double, size: Double, start: Double = 0, frames: Int) -> [Frame] {
    (0..<frames).map { index in
        Frame(time: start + Double(index) * 8, contacts: [Contact(id: id, x: x, y: y, size: size)], sinceKeyPress: 5000)
    }
}

/// Adds a still contact to every frame.
private func with(_ frames: [Frame], id: Int, x: Double, y: Double, size: Double) -> [Frame] {
    frames.map { frame in
        var copy = frame
        copy.contacts.insert(Contact(id: id, x: x, y: y, size: size), at: 0)
        return copy
    }
}

@Suite struct PerContactTests {
    @Test func aPalmRestingOnTheLeftEdgeDoesNotBlockARightEdgeSlide() {
        var frames = resting(id: 9, x: 0.03, y: 0.25, size: 3.0, frames: 120)
        frames += with(slide(x: 0.97, from: 0.3, to: 0.7, start: 960), id: 9, x: 0.03, y: 0.25, size: 3.0)
        #expect(began(run(frames)) == .right)
    }

    @Test func aStillFingerSizedThumbDoesNotBlockASlide() {
        var frames = resting(id: 9, x: 0.48, y: 0.02, size: 0.7, frames: 60)
        frames += with(slide(x: 0.97, from: 0.3, to: 0.7, start: 480), id: 9, x: 0.48, y: 0.02, size: 0.7)
        #expect(began(run(frames)) == .right)
    }

    @Test func aFingerLandingWithTheSlideStillBlocksIt() {
        // Two-finger scroll whose second finger lands 40 ms after the first.
        var frames = slide(x: 0.97, from: 0.3, to: 0.3, steps: 4)
        frames += (0...20).map { index in
            Frame(
                time: 40 + Double(index) * 8,
                contacts: [
                    Contact(id: 1, x: 0.97, y: 0.3 + Double(index) * 0.02, size: 0.7),
                    Contact(id: 2, x: 0.85, y: 0.3 + Double(index) * 0.02, size: 0.7),
                ], sinceKeyPress: 5000)
        }
        #expect(began(run(frames)) == nil)
    }

    @Test func aRestingContactThatMovesWithTheTouchBlocksIt() {
        var frames = resting(id: 2, x: 0.85, y: 0.3, size: 0.7, frames: 60)
        frames += (0...20).map { index in
            Frame(
                time: 480 + Double(index) * 8,
                contacts: [
                    Contact(id: 2, x: 0.85, y: 0.3 + Double(index) * 0.02, size: 0.7),
                    Contact(id: 1, x: 0.97, y: 0.3 + Double(index) * 0.02, size: 0.7),
                ], sinceKeyPress: 5000)
        }
        #expect(began(run(frames)) == nil)
    }

    @Test func aRejectedTouchBlocksOnlyItself() {
        // A finger held still on the right edge outlives the activation window; a left-edge slide still works.
        var frames = resting(id: 2, x: 0.98, y: 0.5, size: 0.7, frames: 100)
        frames += with(slide(x: 0.02, from: 0.7, to: 0.3, start: 800), id: 2, x: 0.98, y: 0.5, size: 0.7)
        #expect(began(run(frames)) == .left)
    }

    @Test func aPalmThatGrowsRightAfterActivationIsUndone() {
        var frames = slide(x: 0.02, from: 0.3, to: 0.36, steps: 6, size: 0.6)
        frames += (1...10).map { index in
            Frame(
                time: 48 + Double(index) * 8,
                contacts: [Contact(id: 1, x: 0.02, y: 0.36 + Double(index) * 0.002, size: 0.6 + Double(index) * 0.2)],
                sinceKeyPress: 5000)
        }
        let events = run(frames)
        #expect(began(events) == .left)
        #expect(events.contains(.cancelled(.left, revert: true)))
    }

    @Test func aSlightlyBroadFingerStillCounts() {
        #expect(began(run(slide(x: 0.02, from: 0.7, to: 0.3, size: 1.15))) == .left)
    }

    @Test func aTouchStartingNineMillimetresInCounts() {
        #expect(began(run(slide(x: 0.915, from: 0.3, to: 0.7))) == .right)
    }

    @Test func verdictsExplainEveryEdgeTouch() {
        var recognizer = EdgeRecognizer()
        var frames = slide(x: 0.97, from: 0.3, to: 0.7, sinceKey: 300)
        frames.append(Frame(time: 200, contacts: []))
        frames += slide(x: 0.97, from: 0.3, to: 0.7, start: 300, id: 2)
        frames.append(Frame(time: 500, contacts: []))
        frames += slide(x: 0.88, from: 0.3, to: 0.7, start: 600, id: 3)
        frames.append(Frame(time: 800, contacts: []))
        for frame in frames { _ = recognizer.feed(frame) }
        let verdicts = recognizer.drainVerdicts()
        #expect(verdicts.map(\.rejection) == [.typing, nil, .outsideBand])
        #expect(recognizer.drainVerdicts().isEmpty)
    }
}

@Suite struct TypingTests {
    @Test func aPalmBrushingTheOuterEdgeSoonAfterTypingDoesNotSlide() {
        #expect(began(run(slide(x: 0.005, from: 0.5, to: 0.7, sinceKey: 1000))) == nil)
        #expect(began(run(slide(x: 0.995, from: 0.5, to: 0.7, sinceKey: 1000))) == nil)
    }

    @Test func theSameSlideFurtherInStillStarts() {
        #expect(began(run(slide(x: 0.05, from: 0.5, to: 0.7, sinceKey: 1000))) == .left)
    }

    @Test func atTheOuterEdgeASlideStartsOnceTypingHasStopped() {
        #expect(began(run(slide(x: 0.005, from: 0.5, to: 0.7, sinceKey: 1300))) == .left)
    }
}

@Suite struct PeekTests {
    @Test func aFingerRestingOnAnEdgeIsTouchedAndReleasedOnLift() {
        let events = run(slide(x: 0.97, from: 0.5, to: 0.5, steps: 15))
        #expect(events.first == .touched(.right))
        #expect(events.last == .released(.right))
        #expect(began(events) == nil)
    }

    @Test func aQuickTapIsNotTouched() {
        let events = run(slide(x: 0.97, from: 0.5, to: 0.5, steps: 5))
        #expect(!events.contains(.touched(.right)))
    }

    @Test func aTouchThatBecomesASlideIsNotReleased() {
        var frames = slide(x: 0.02, from: 0.5, to: 0.5, steps: 16)
        frames += slide(x: 0.02, from: 0.5, to: 0.8, start: 136)
        let events = run(frames)
        #expect(events.first == .touched(.left))
        #expect(began(events) == .left)
        #expect(!events.contains(.released(.left)))
        #expect(events.last == .ended(.left))
    }

    @Test func aTouchRejectedWhileTypingIsNeverTouched() {
        let events = run(slide(x: 0.02, from: 0.5, to: 0.5, steps: 15, sinceKey: 100))
        #expect(!events.contains(.touched(.left)))
    }

    @Test func aFingerSettlingSoonAfterTypingDoesNotShowTheLevel() {
        // Past the 800 ms that blocks a slide, but inside the 2 s that blocks the level for a resting touch.
        let events = run(slide(x: 0.95, from: 0.5, to: 0.5, steps: 40, sinceKey: 1000))
        #expect(!events.contains(.touched(.right)))
    }

    @Test func aContactGrowingTowardsPalmSizeDoesNotShowTheLevel() {
        let events = run(slide(x: 0.97, from: 0.5, to: 0.5, steps: 40, size: 1.1))
        #expect(!events.contains(.touched(.right)))
    }

    @Test func aPointerCrossingTheEdgeDoesNotShowTheLevel() {
        let frames = (0...20).map { index in
            Frame(
                time: Double(index) * 8, contacts: [Contact(id: 1, x: 0.99 - Double(index) * 0.0008, y: 0.5, size: 0.6)],
                sinceKeyPress: 5000)
        }
        #expect(!run(frames).contains(.touched(.right)))
    }

    @Test func aRestingTouchPastTheWindowIsReleased() {
        let events = run(slide(x: 0.97, from: 0.5, to: 0.5, steps: 100))
        #expect(events.first == .touched(.right))
        #expect(events.filter { $0 == .released(.right) }.count == 1)
    }
}

/// One finger moving in a straight line from `a` to `b` (pad shares), 8 ms a frame.
private func line(from a: (Double, Double), to b: (Double, Double), steps: Int = 30) -> [Frame] {
    (0...steps).map { index in
        let t = Double(index) / Double(steps)
        return Frame(
            time: Double(index) * 8,
            contacts: [Contact(id: 1, x: a.0 + (b.0 - a.0) * t, y: a.1 + (b.1 - a.1) * t, size: 0.7)],
            sinceKeyPress: 5000)
    }
}

@Suite struct PointerTests {
    private let width = Surface.macBookPro14.widthMillimetres
    private let height = Surface.macBookPro14.heightMillimetres
    /// A wider edge band, 15 mm.
    private var wide: GestureThresholds {
        var thresholds = GestureThresholds()
        thresholds.band = 0.12
        return thresholds
    }

    @Test func aDiagonalPointerMoveAtTheOuterEdgeDoesNotSlide() {
        // 3 mm in from the edge, going up as much as sideways.
        let frames = line(from: (1 - 3 / width, 0.3), to: (1 - 23 / width, 0.3 + 20 / height))
        #expect(began(run(frames)) == nil)
    }

    @Test func aNearlyVerticalPointerMoveThirteenMillimetresInDoesNotSlide() {
        // Up 10 mm while drifting 3 mm sideways: fine for the outer edge, too slanted this far in.
        let frames = line(from: (1 - 13 / width, 0.3), to: (1 - 16 / width, 0.3 + 10 / height))
        #expect(began(run(frames, thresholds: wide)) == nil)
    }

    @Test func aStraightSlideThirteenMillimetresInStillStarts() {
        let frames = line(from: (1 - 13 / width, 0.3), to: (1 - 13.2 / width, 0.3 + 20 / height))
        #expect(began(run(frames, thresholds: wide)) == .right)
    }

    @Test func aSlideThatLeavesTheEdgeEarlyIsUndone() {
        // Starts straight up at the edge, then the finger heads left across the pad.
        let up = line(from: (0.99, 0.3), to: (0.99, 0.3 + 4 / height), steps: 6)
        let across = (1...20).map { index in
            Frame(
                time: up.last!.time + Double(index) * 8,
                contacts: [Contact(id: 1, x: 0.99 - Double(index) * 1 / width, y: 0.3 + 4 / height, size: 0.7)],
                sinceKeyPress: 5000)
        }
        let events = run(up + across)
        #expect(began(events) == .right)
        #expect(events.contains(.cancelled(.right, revert: true)))
    }

    @Test func aCalibratedLongerActivationKeepsItsSlopeAllowance() {
        // Activation at 3 mm: 2.1 mm sideways on the way is inside 0.8 × 3, so the early 2 mm gate must not cut it.
        var thresholds = GestureThresholds()
        thresholds.activationMillimetres = 3
        let frames = line(from: (1 - 2 / width, 0.3), to: (1 - 4.2 / width, 0.3 + 3.2 / height), steps: 20)
        #expect(began(run(frames, thresholds: thresholds)) == .right)
    }

    @Test func aSlantedMoveFarInIsReportedAsDiagonal() {
        var recognizer = EdgeRecognizer(thresholds: wide)
        for frame in line(from: (1 - 12 / width, 0.3), to: (1 - 18 / width, 0.3 + 4 / height)) {
            _ = recognizer.feed(frame)
        }
        _ = recognizer.feed(Frame(time: 1000, contacts: []))
        #expect(recognizer.drainVerdicts().first?.rejection == .diagonal)
    }

    @Test func aLongPushThatDriftsKeepsGoing() {
        // The boost push that was undone on 2026-12-13: 41.7 mm up, 8.2 mm sideways on the way.
        let frames = line(from: (0.01, 0.1), to: (0.01 + 8.6 / width, 0.1 + 42 / height), steps: 60)
        let events = run(frames)
        #expect(began(events) == .left)
        // Still running on the last frame: the only end is the lift.
        #expect(!events.contains(.cancelled(.left, revert: true)))
        #expect(events.filter { $0 == .ended(.left) }.count <= 1)
        #expect(travel(events) > 40 / height)
    }

    @Test func aSlideThatWobblesAFewMillimetresKeepsGoing() {
        let frames = line(from: (0.99, 0.2), to: (1 - 7 / width, 0.7))
        let events = run(frames)
        #expect(began(events) == .right)
        #expect(!events.contains(.cancelled(.right, revert: true)))
    }
}

@Suite struct LiftFrameTests {
    @Test func aLiftingFrameNeitherStartsASlideNorMovesOne() {
        var recognizer = EdgeRecognizer()
        // 1.2 mm up near the right edge (below the 1.5 mm needed), then the lifting frame jumps another 2 mm.
        var events: [EdgeEvent] = []
        for index in 0..<8 {
            let y = 0.3 + Double(index) * 0.15 / 76.8 * 1.2 / 1.05
            events += recognizer.feed(Frame(time: Double(index) * 8, contacts: [Contact(id: 1, x: 0.98, y: y, size: 0.8)]))
        }
        events += recognizer.feed(
            Frame(time: 64, contacts: [Contact(id: 1, x: 0.98, y: 0.3 + 3.2 / 76.8, size: 0.8, lifting: true)]))
        events += recognizer.feed(Frame(time: 72, contacts: []))
        #expect(began(events) == nil)
    }

    @Test func theFirstMoveKnowsHowLongItTook() {
        var recognizer = EdgeRecognizer()
        // A slow start: activation comes well after touch-down, and the recognizer says how long after.
        for index in 0..<40 {
            let y = 0.3 + Double(index) * 0.0006
            _ = recognizer.feed(Frame(time: Double(index) * 8, contacts: [Contact(id: 1, x: 0.99, y: y, size: 0.8)]))
            if recognizer.isActive { break }
        }
        #expect(recognizer.isActive)
        #expect(recognizer.activationLead > 100)
    }

    @Test func aCalibratedLargerFingerIsNotUndoneAsAPalm() {
        var thresholds = GestureThresholds()
        thresholds.maxContactSize = 1.475
        var recognizer = EdgeRecognizer(thresholds: thresholds)
        var events: [EdgeEvent] = []
        for index in 0..<30 {
            let y = 0.3 + Double(index) * 0.004
            events += recognizer.feed(
                Frame(time: Double(index) * 8, contacts: [Contact(id: 1, x: 0.99, y: y, size: 1.35)]))
        }
        #expect(began(events) == .right)
        #expect(!events.contains { if case .cancelled = $0 { true } else { false } })
    }

    /// One contact shaped like the heel of a hand (driver class 7, drawn out 2.4 to 1) at the very left edge.
    private func heel(from y0: Double, to y1: Double, steps: Int = 20, start: Double = 0) -> [Frame] {
        (0...steps).map { index in
            let y = y0 + (y1 - y0) * Double(index) / Double(steps)
            return Frame(
                time: start + Double(index) * 8,
                contacts: [Contact(id: 1, x: 0.002, y: y, size: 0.9, fingerID: 7, elongation: 2.4)],
                sinceKeyPress: 20000)
        }
    }

    @Test func theHeelOfAHandShiftingOnTheEdgeIsNotASlide() {
        // Recorded 2026-12-14: such contacts moved 1.5-2 mm and changed the brightness.
        #expect(began(run(heel(from: 0.33, to: 0.33 + 2 / 76.8))) == nil)
    }

    @Test func theHeelStillSlidesWhenItPlainlyTravels() {
        #expect(began(run(heel(from: 0.3, to: 0.3 + 12 / 76.8))) == .left)
    }

    @Test func aRoundFingerAtTheEdgeStartsAtOnce() {
        let frames = (0...20).map { index in
            Frame(
                time: Double(index) * 8,
                contacts: [Contact(id: 1, x: 0.002, y: 0.33 + 2 / 76.8 * Double(index) / 20, size: 0.9, fingerID: 7,
                    elongation: 1.3)],
                sinceKeyPress: 20000)
        }
        #expect(began(run(frames)) == .left)
    }
}
