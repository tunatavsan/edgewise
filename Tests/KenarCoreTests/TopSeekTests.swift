import Testing

@testable import KenarCore

private let width = Surface.macBookPro14.widthMillimetres
private let height = Surface.macBookPro14.heightMillimetres

/// One finger resting at `from` for `rest` frames (the hold that arms a seek), then moving to `to` (x, y in 0...1,
/// y up) over `steps` frames, 8 ms apart, then lifted.
private func stroke(
    from: (Double, Double), to: (Double, Double), steps: Int = 30, start: Double = 0, sinceKeyPress: Double = 5000,
    size: Double = 0.6, rest: Int = 30
) -> [Frame] {
    var frames = (0..<rest).map { index -> Frame in
        Frame(
            time: start + Double(index) * 8, contacts: [Contact(id: 1, x: from.0, y: from.1, size: size)],
            sinceKeyPress: sinceKeyPress + Double(index) * 8)
    }
    let moving = start + Double(rest) * 8
    frames += (0...steps).map { index -> Frame in
        let t = Double(index) / Double(steps)
        return Frame(
            time: moving + Double(index) * 8,
            contacts: [Contact(id: 1, x: from.0 + (to.0 - from.0) * t, y: from.1 + (to.1 - from.1) * t, size: size)],
            sinceKeyPress: sinceKeyPress + Double(rest + index) * 8)
    }
    frames.append(Frame(time: moving + Double(steps + 1) * 8, contacts: []))
    return frames
}

private func run(_ frames: [Frame], sliding: Bool = false) -> [SeekEvent] {
    var seek = TopSeek()
    return frames.flatMap { seek.feed($0, sliding: sliding) }
}

private func ended(_ events: [SeekEvent]) -> Double? {
    for case .ended(let millimetres) in events { return millimetres }
    return nil
}

@Suite struct TopSeekTests {
    @Test func aSeekLandingTenMillimetresDownAndArcingStillSeeks() {
        // Lands 10 mm down and sags 8 mm over 40 mm sideways: the author's seeks are not dead level.
        let events = run(stroke(from: (0.3, 1 - 10 / height), to: (0.3 + 40 / width, 1 - 18 / height), steps: 40))
        #expect(events.contains(.began))
        #expect(!events.contains(.cancelled))
        #expect((ended(events) ?? 0) > 39)
    }

    @Test func aClearDropBelowTheLandingCallsTheSeekOff() {
        // 15 mm sideways along the top, then 14 mm straight down before lifting.
        var frames = stroke(from: (0.4, 0.95), to: (0.4 + 15 / width, 0.95), steps: 15)
        frames.removeLast()
        frames += stroke(
            from: (0.4 + 15 / width, 0.95), to: (0.4 + 15 / width, 0.95 - 14 / height), steps: 14, start: 128
        ).dropFirst()
        let events = run(frames)
        #expect(events.contains(.began))
        #expect(events.contains(.cancelled))
        #expect(ended(events) == nil)
    }

    @Test func aSidewaysSlideAlongTheTopSeeks() {
        let events = run(stroke(from: (0.4, 0.97), to: (0.4 + 30 / width, 0.97)))
        #expect(events.contains(.began))
        let travel = ended(events) ?? 0
        #expect(abs(travel - 30) < 0.5)
        #expect(!events.contains(.cancelled))
    }

    @Test func aSlideToTheLeftSeeksBack() {
        let events = run(stroke(from: (0.6, 0.95), to: (0.6 - 20 / width, 0.95)))
        #expect((ended(events) ?? 0) < -19)
    }

    @Test func aTouchLowerDownIsNotASeek() {
        let events = run(stroke(from: (0.4, 0.55), to: (0.4 + 30 / width, 0.55)))
        #expect(!events.contains(.began))
        // Logged with where it landed, to tune the strip.
        #expect(events.contains { event in
            if case .passed(.low, _, let landed) = event { abs(landed - 0.45 * height) < 0.1 } else { false }
        })
    }

    @Test func aTouchFarBelowTheTopIsNotEvenLogged() {
        #expect(run(stroke(from: (0.4, 0.5), to: (0.4 + 30 / width, 0.5))).isEmpty)
    }

    @Test func aSidewaysSlideFromATopCornerSeeks() {
        // Recorded 2026-12-13 21:25: landed 11.6 mm down in the top right corner (the volume edge's strip) and went
        // 51 mm left. An edge slide goes up and down, so this one is the seek's.
        let y = 1 - 11.6 / height
        let events = run(stroke(from: (0.97, y), to: (0.97 - 51 / width, y)))
        #expect(events.contains(.began))
        #expect(abs((ended(events) ?? 0) + 51) < 1)
    }

    @Test func aFingerThatRollsAsItLandsThenRunsStraightSeeks() {
        // 2.5 mm down over the first 3 mm sideways (bent, at that point), then 17 mm level.
        let y = 1 - 11.8 / height
        var frames = stroke(from: (0.4, y), to: (0.4 + 3 / width, y - 2.5 / height), steps: 5)
        frames.removeLast()
        frames += stroke(
            from: (0.4 + 3 / width, y - 2.5 / height), to: (0.4 + 20 / width, y - 2.5 / height), steps: 20, start: 48
        ).dropFirst()
        let events = run(frames)
        #expect(events.contains(.began))
    }

    @Test func aThumbRestingLowDoesNotCallTheSeekOff() {
        // 2026-12-14 16:25: seeks called off by a second touch. A thumb resting near the bottom is not a finger.
        let y = 1 - 10 / height
        let frames = stroke(from: (0.4, y), to: (0.4 - 20 / width, y)).enumerated().map { index, frame in
            guard index > 3, !frame.contacts.isEmpty else { return frame }
            return Frame(
                time: frame.time, contacts: frame.contacts + [Contact(id: 2, x: 0.3, y: 0.1, size: 0.9)],
                sinceKeyPress: frame.sinceKeyPress)
        }
        let events = run(frames)
        #expect(events.contains(.began))
        #expect(ended(events) != nil)
    }

    @Test func aSecondFingerUpTopStillCallsTheSeekOff() {
        let y = 1 - 10 / height
        // The second finger comes once the seek runs: after the 30-frame rest and a few millimetres.
        let frames = stroke(from: (0.4, y), to: (0.4 - 20 / width, y)).enumerated().map { index, frame in
            guard index > 40, !frame.contacts.isEmpty else { return frame }
            return Frame(
                time: frame.time, contacts: frame.contacts + [Contact(id: 2, x: 0.6, y: y, size: 0.6)],
                sinceKeyPress: frame.sinceKeyPress)
        }
        let events = run(frames)
        #expect(events.contains(.cancelled))
        #expect(ended(events) == nil)
    }

    @Test func aLevelStrokeTowardsTheMiddleDoesNotSeek() {
        // The author found the strip reached the middle of the pad (2026-12-14 18:27): 20.5 and 28.5 mm down no
        // longer seek, however level and long.
        for landed in [20.5, 28.5] {
            let y = 1 - landed / height
            #expect(!run(stroke(from: (0.5, y), to: (0.5 + 26 / width, y))).contains(.began))
        }
    }

    @Test func aSeekLandingThirteenMillimetresDownSeeks() {
        // Recorded 2026-12-14 18:22: landed 13.0 mm down, 30 mm sideways.
        let y = 1 - 13 / height
        let events = run(stroke(from: (0.5, y), to: (0.5 + 30 / width, y)))
        #expect(events.contains(.began))
    }

    @Test func aPointerMoveDownwardsFromTheTopIsNotASeek() {
        // Down 20 mm while going 10 mm sideways: a pointer move, too slanted.
        let events = run(stroke(from: (0.5, 0.97), to: (0.5 + 10 / width, 0.97 - 20 / height)))
        #expect(!events.contains(.began))
        #expect(events.contains { if case .passed(.crooked, _, _) = $0 { true } else { false } })
    }

    @Test func aFastPointerMoveFromJustBelowTheTopIsNotASeek() {
        // Recorded 2026-12-13: landed 7.8 mm from the top, 8.5 mm sideways in 72 ms, then curved down.
        let events = run(stroke(from: (0.52, 1 - 7.8 / height), to: (0.52 - 21 / width, 1 - 20.6 / height), steps: 17))
        #expect(!events.contains(.began))
    }

    @Test func noSeekRightAfterTyping() {
        let events = run(stroke(from: (0.4, 0.97), to: (0.4 + 30 / width, 0.97), sinceKeyPress: 300))
        #expect(!events.contains(.began))
        #expect(events.contains { if case .passed(.typing, _, _) = $0 { true } else { false } })
    }

    @Test func aFingerRestingThenMovingIsNotASeek() {
        // Still for a second, then sideways: resting there, not seeking.
        var frames = (0...125).map { index in
            Frame(time: Double(index) * 8, contacts: [Contact(id: 1, x: 0.4, y: 0.97, size: 0.6)], sinceKeyPress: 5000)
        }
        frames += stroke(from: (0.4, 0.97), to: (0.4 + 20 / width, 0.97), start: 1008).dropFirst()
        let events = run(frames)
        #expect(!events.contains(.began))
    }

    @Test func leavingTheEdgeCallsTheSeekOff() {
        var frames = stroke(from: (0.4, 0.97), to: (0.4 + 15 / width, 0.97))
        frames.removeLast()
        let last = frames.last!.time
        frames += (1...20).map { index in
            Frame(
                time: last + Double(index) * 8,
                contacts: [Contact(id: 1, x: 0.4 + 15 / width, y: 0.97 - Double(index) * 1.5 / height, size: 0.6)],
                sinceKeyPress: 5000)
        }
        frames.append(Frame(time: last + 200, contacts: []))
        let events = run(frames)
        #expect(events.contains(.began))
        #expect(events.contains(.cancelled))
        #expect(ended(events) == nil)
    }

    @Test func aSecondFingerCallsTheSeekOff() {
        var frames = stroke(from: (0.4, 0.97), to: (0.4 + 15 / width, 0.97))
        frames.removeLast()
        let last = frames.last!
        frames.append(
            Frame(
                time: last.time + 8, contacts: last.contacts + [Contact(id: 2, x: 0.6, y: 0.7, size: 0.6)],
                sinceKeyPress: 5000))
        let events = run(frames)
        #expect(events.contains(.cancelled))
    }

    @Test func aLiftingFrameEndsTheSeekWhereTheFingerWas() {
        var frames = stroke(from: (0.4, 0.97), to: (0.4 + 20 / width, 0.97))
        frames.removeLast()
        let last = frames.last!
        // The lifting frame jumps 5 mm: it must not count.
        frames.append(
            Frame(
                time: last.time + 8,
                contacts: [Contact(id: 1, x: 0.4 + 25 / width, y: 0.97, size: 0.3, lifting: true)],
                sinceKeyPress: 5000))
        let travel = ended(run(frames)) ?? 0
        #expect(abs(travel - 20) < 0.5)
    }

    @Test func noSeekWhileAnEdgeSlideRuns() {
        let events = run(stroke(from: (0.4, 0.97), to: (0.4 + 30 / width, 0.97)), sliding: true)
        #expect(events.isEmpty)
    }

    @Test func secondsFollowTheSongsLength() {
        // A three-minute song: about 1.8 s a millimetre; very short and very long ones are clamped.
        #expect(abs(TopSeek.seconds(forMillimetres: 10, duration: 180) - 18) < 1e-9)
        #expect(TopSeek.seconds(forMillimetres: 10, duration: 30) == 5)
        #expect(TopSeek.seconds(forMillimetres: 10, duration: 3600) == 20)
        #expect(TopSeek.seconds(forMillimetres: -10, duration: 180) < 0)
    }

    @Test func aStrokeThatMovesAsItLandsIsAPointerMoveNotASeek() {
        // The author's pointer moves along the top kept jumping the song (2026-12-14).
        let events = run(stroke(from: (0.4, 0.95), to: (0.4 + 30 / width, 0.95), rest: 0))
        #expect(!events.contains(.armed))
        #expect(!events.contains(.began))
        #expect(events.contains { if case .passed(.hurried, _, _) = $0 { true } else { false } })
    }

    @Test func restingArmsTheSeekBeforeItStarts() {
        let events = run(stroke(from: (0.4, 0.95), to: (0.4 + 30 / width, 0.95)))
        let armed = events.firstIndex(of: .armed)
        let began = events.firstIndex(of: .began)
        #expect(armed != nil && began != nil && armed! < began!)
    }

    @Test func withoutTheHoldAStrokeSeeksAtOnce() {
        var seek = TopSeek()
        seek.holdMilliseconds = 0
        let events = stroke(from: (0.4, 0.95), to: (0.4 + 30 / width, 0.95), rest: 0).flatMap { seek.feed($0, sliding: false) }
        #expect(!events.contains(.armed))
        #expect(events.contains(.began))
    }
}
