import Foundation
import Testing

@testable import EdgewiseCore

/// Trackpad height share that moves a level by `percent` at sensitivity 1 and gain 1 (usable height is 0.85).
private func travel(_ percent: Double) -> Double { percent / 100 * 0.85 }

private func volume(
    start: Double, sensitivity: Double = 1, inverted: Bool = false, acceleration: Acceleration = .none
) -> LevelMapper {
    LevelMapper(
        start: start, sensitivity: sensitivity, inverted: inverted, detentPercent: 0, step: 0.05,
        acceleration: acceleration)
}

private func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

@Suite struct SteppedLevelTests {
    @Test func theStartLevelHoldsUntilTheFingerHasMoved() {
        var mapper = volume(start: 0.37)
        #expect(mapper.apply(travel(1)) == nil)
        #expect(close(mapper.level, 0.37))
    }

    @Test func theFirstStepLandsOnTheNextLineInTheDirectionOfTravel() {
        var up = volume(start: 0.37)
        #expect(up.apply(travel(2)) == .detent)
        #expect(close(up.level, 0.40))

        var down = volume(start: 0.37)
        #expect(down.apply(-travel(2)) == .detent)
        #expect(close(down.level, 0.35))

        var onLine = volume(start: 0.35)
        _ = onLine.apply(travel(2))
        #expect(close(onLine.level, 0.40))
    }

    @Test func aSlideMovesInWholeFivePercentSteps() {
        var mapper = volume(start: 0.5)
        var seen: [Double] = []
        for _ in 0..<400 {
            _ = mapper.apply(travel(0.125))  // 50 % in total, in tiny moves
            if seen.last != mapper.level { seen.append(mapper.level) }
        }
        #expect(seen.dropFirst().allSatisfy { close($0 * 20, ($0 * 20).rounded()) })
        #expect(zip(seen, seen.dropFirst()).allSatisfy { close($1 - $0, 0.05) })
        #expect(close(mapper.level, 1))
    }

    @Test func tremblingOnAStepBoundaryChangesTheLevelOnce() {
        var mapper = volume(start: 0.5)
        _ = mapper.apply(travel(2))  // 0.55, position anchored at 0.55
        _ = mapper.apply(travel(3.0))  // position 0.58, just below the 0.5833 boundary
        var changes = 0
        var level = mapper.level
        for index in 0..<60 {
            _ = mapper.apply(travel(index.isMultiple(of: 2) ? 0.75 : -0.75))
            if mapper.level != level {
                changes += 1
                level = mapper.level
            }
        }
        #expect(changes == 1)
        #expect(close(mapper.level, 0.60))
    }

    @Test func turningBackNeedsMoreThanAThirdOfAStep() {
        var mapper = volume(start: 0.5)
        _ = mapper.apply(travel(2))  // 0.55
        _ = mapper.apply(-travel(3.0))
        #expect(close(mapper.level, 0.55))
        _ = mapper.apply(-travel(0.5))
        #expect(close(mapper.level, 0.50))
    }

    @Test func zeroTicksOnceAndPushingFurtherIsSilent() {
        var mapper = volume(start: 0.10)
        #expect(mapper.apply(-travel(2)) == .detent)  // 0.05
        #expect(mapper.apply(-travel(2)) == nil)
        #expect(mapper.apply(-travel(2)) == .limit)
        #expect(mapper.level == 0)
        #expect(mapper.apply(-travel(5)) == nil)
    }

    @Test func fullVolumeTicksOnceAndALaterReturnTicksAgain() {
        var mapper = volume(start: 0.90)
        var limits = 0
        for _ in 0..<60 where mapper.apply(travel(1)) == .limit { limits += 1 }
        #expect(limits == 1)
        #expect(mapper.level == 1)
        _ = mapper.apply(-travel(8))
        #expect(mapper.level < 1)
        #expect(mapper.apply(travel(8)) == .limit)
    }

    @Test func startingMutedClimbsToFivePercent() {
        var mapper = volume(start: 0)
        #expect(mapper.apply(travel(1)) == nil)
        #expect(mapper.apply(travel(1)) == .detent)
        #expect(close(mapper.level, 0.05))
    }

    @Test func startingAtFullVolumeDoesNotTickRightAway() {
        var mapper = volume(start: 1)
        #expect(mapper.apply(travel(5)) == nil)
        #expect(mapper.apply(-travel(2)) == .detent)
        #expect(close(mapper.level, 0.95))
    }

    @Test func quartersTickAsMarks() {
        var mapper = volume(start: 0.45)
        #expect(mapper.apply(travel(2)) == .mark)
        #expect(close(mapper.level, 0.50))
    }

    @Test func invertedFlipsTheDirectionOfSteps() {
        var mapper = volume(start: 0.5, inverted: true)
        _ = mapper.apply(-travel(2))
        #expect(close(mapper.level, 0.55))
    }

    @Test func sensitivityScalesTheTravelPerStep() {
        var mapper = volume(start: 0.5, sensitivity: 0.5)
        _ = mapper.apply(travel(2))  // counts as 1 %: still held
        #expect(close(mapper.level, 0.50))
        _ = mapper.apply(travel(2))  // 2 % in total: first step
        #expect(close(mapper.level, 0.55))
    }
}

@Suite struct AccelerationTests {
    @Test func theGainCurveHasThreeZones() {
        let curve = Acceleration.brightness
        #expect(curve.gain(at: 0) == 0.5)  // a crawl: fine control
        #expect(curve.gain(at: 0.13) == 0.5)
        #expect(close(curve.gain(at: 0.33), 1))
        #expect(curve.gain(at: 0.5) == 1)  // ordinary speeds move 1:1
        #expect(curve.gain(at: 0.78) == 1)
        #expect(close(curve.gain(at: 1.95), 3))  // a flick
        #expect(close(curve.gain(at: 9), 3))
        var last = 0.0
        for speed in stride(from: 0.0, through: 3.0, by: 0.05) {
            #expect(curve.gain(at: speed) >= last)
            last = curve.gain(at: speed)
        }
        #expect(Acceleration.volume.gain(at: 0) == 0.75)
        #expect(Acceleration.none.gain(at: 0) == 1)
        #expect(Acceleration.none.gain(at: 5) == 1)
    }

    @Test func aCrawlMovesHalfAsFar() {
        var plain = LevelMapper(start: 0.2, sensitivity: 1, inverted: false, detentPercent: 0)
        var accelerated = LevelMapper(
            start: 0.2, sensitivity: 1, inverted: false, detentPercent: 0, acceleration: .brightness)
        for _ in 0..<40 {  // 0.06 heights per second, about 5 mm/s
            _ = plain.apply(0.0005, dt: 0.008)
            _ = accelerated.apply(0.0005, dt: 0.008)
        }
        #expect(close(accelerated.level - 0.2, (plain.level - 0.2) / 2))
    }

    @Test func anOrdinarySlideIsNearlyLinear() {
        var plain = LevelMapper(start: 0.2, sensitivity: 1, inverted: false, detentPercent: 0)
        var accelerated = LevelMapper(
            start: 0.2, sensitivity: 1, inverted: false, detentPercent: 0, acceleration: .brightness)
        for _ in 0..<40 {  // 0.5 heights per second, about 38 mm/s
            _ = plain.apply(0.004, dt: 0.008)
            _ = accelerated.apply(0.004, dt: 0.008)
        }
        let ratio = (accelerated.level - 0.2) / (plain.level - 0.2)
        #expect(ratio > 0.94 && ratio <= 1.0001)
    }

    @Test func aFlickTravelsFurtherThanASlowSlideOfTheSameDistance() {
        var plain = LevelMapper(start: 0, sensitivity: 1, inverted: false, detentPercent: 0)
        var accelerated = LevelMapper(
            start: 0, sensitivity: 1, inverted: false, detentPercent: 0, acceleration: .brightness)
        for _ in 0..<12 {  // 2.5 heights per second, about 190 mm/s
            _ = plain.apply(0.02, dt: 0.008)
            _ = accelerated.apply(0.02, dt: 0.008)
        }
        #expect(accelerated.level > min(plain.level * 1.5, 1))
    }

    @Test func oneJitteryFrameDoesNotSpikeTheGain() {
        var mapper = LevelMapper(
            start: 0.5, sensitivity: 1, inverted: false, detentPercent: 0, acceleration: .brightness)
        _ = mapper.apply(0.0005, dt: 0.008)
        let before = mapper.level
        _ = mapper.apply(0.02, dt: 0.008)  // one 2.5 heights per second frame after a near stop
        #expect(mapper.level - before < 0.02 / 0.85 * 1.5)  // unsmoothed it would be 3x
    }

    @Test func volumeFlicksAreCappedBelowBrightnessFlicks() {
        #expect(Acceleration.volume.gain(at: 5) < Acceleration.brightness.gain(at: 5))
    }
}

@Suite struct MagnetTests {
    private func mapper(start: Double, points: [Double]) -> LevelMapper {
        LevelMapper(
            start: start, sensitivity: 1, inverted: false, detentPercent: 0, magnet: Magnet(points: points))
    }

    @Test func aSlowSlideLandsOnAPointHoldsThenCarriesOnWithoutAJump() {
        var level = mapper(start: 0.5, points: [0.6])
        var ticks: [Tick] = []
        var levels: [Double] = []
        for _ in 0..<120 {  // 0.25 heights per second
            if let tick = level.apply(0.002, dt: 0.008) { ticks.append(tick) }
            levels.append(level.level)
        }
        #expect(ticks.contains(.mark))
        let held = levels.filter { $0 == 0.6 }.count
        #expect(held >= 15 && held <= 25)  // 0.04 heights of finger travel at 0.002 a frame
        // Only the pull onto the point jumps, and by no more than the pull-in; letting go never does.
        for (a, b) in zip(levels, levels.dropFirst()) { #expect(b - a < Magnet(points: []).pullIn + 0.003) }
        let leaving = zip(levels, levels.dropFirst()).first { $0 == 0.6 && $1 > 0.6 }
        #expect(leaving.map { $1 - $0 < 0.003 } == true)
        #expect(levels.contains { $0 > 0.601 && $0 < 0.61 })  // values just past the point stay reachable
        #expect(levels.last! > 0.7)
    }

    @Test func aFastSlidePassesStraightThrough() {
        var level = mapper(start: 0.5, points: [0.6])
        _ = level.apply(0.0, dt: 0.008)
        var ticks: [Tick] = []
        for _ in 0..<6 {  // 2.5 heights per second, after a short run-up below the point
            if let tick = level.apply(0.02, dt: 0.008) { ticks.append(tick) }
        }
        #expect(!ticks.contains(.mark) || level.level > 0.6)
        #expect(level.heldPoint == nil)
        #expect(level.level > 0.6)
    }

    @Test func aSlowFingerJustShortOfAPointIsPulledOntoIt() {
        var level = mapper(start: 0.59, points: [0.6])
        #expect(level.apply(0.001, dt: 0.008) == .mark)
        #expect(level.level == 0.6)
    }

    @Test func liftingWhileGlidingTowardsAPointSettlesOnIt() {
        var level = mapper(start: 0.5, points: [0.56])
        for _ in 0..<6 { _ = level.apply(0.005, dt: 0.008) }  // about 0.6 heights per second
        #expect(level.level < 0.548)
        #expect(level.landing() == 0.56)

        var resting = mapper(start: 0.5, points: [0.56])
        for _ in 0..<6 { _ = resting.apply(0.005, dt: 0.008) }
        for _ in 0..<20 { _ = resting.apply(0, dt: 0.008) }  // the finger stops before lifting
        #expect(resting.landing() == nil)
    }

    @Test func aHeadphoneCeilingStopsAVolumeSlideThatStartsBelowIt() {
        var below = LevelMapper(
            start: 0.4, sensitivity: 1, inverted: false, detentPercent: 0, step: 0.05, ceiling: 0.7)
        var ticks: [Tick] = []
        for _ in 0..<100 { if let tick = below.apply(0.01, dt: 0.05) { ticks.append(tick) } }
        #expect(abs(below.level - 0.7) < 1e-9)
        #expect(ticks.last == .limit)

        var atTheWall = LevelMapper(
            start: 0.7, sensitivity: 1, inverted: false, detentPercent: 0, step: 0.05, ceiling: 0.7)
        for _ in 0..<100 { _ = atTheWall.apply(0.01, dt: 0.05) }
        #expect(atTheWall.level == 1)
    }
}

@Suite struct ScaleTests {
    @Test func brightnessLevelsFollowTheMeasuredCurve() {
        #expect(abs(BrightnessScale.level(forNits: 400, top: 600) - 0.860) < 0.001)
        #expect(abs(BrightnessScale.level(forNits: 200, top: 600) - 0.621) < 0.001)
        #expect(abs(BrightnessScale.nits(at: BrightnessScale.level(forNits: 300, top: 600), top: 600) - 300) < 1e-6)
    }

    @Test func theBoostIsPerceptual() {
        #expect(abs(BoostScale.nits(at: 0, base: 600) - 600) < 1e-9)
        #expect(abs(BoostScale.nits(at: 1, base: 600) - 1600) < 1e-9)
        #expect(abs(BoostScale.nits(at: 0.5, base: 600) - 979.8) < 0.1)
        #expect(abs((BoostScale.fraction(forNits: 800, base: 600) ?? 0) - 0.293) < 0.001)
        #expect(BoostScale.fraction(forNits: 500, base: 600) == nil)
        #expect(BoostScale.fraction(forNits: 1600, base: 600) == nil)
    }
}

@Suite struct LevelSmootherTests {
    @Test func theSpringGlidesWithoutOvershootAndSettles() {
        var smoother = LevelSmoother(value: 0, mode: .spring(omega: 30))
        smoother.retarget(1)
        var last = 0.0
        var at100ms = 0.0
        var at200ms = 0.0
        for frame in 1...120 {
            let value = smoother.advance(by: 1.0 / 120)
            #expect(value >= last)
            #expect(value <= 1)
            last = value
            if frame == 12 { at100ms = value }
            if frame == 24 { at200ms = value }
        }
        #expect(abs(at100ms - (1 - 4 * exp(-3.0))) < 1e-6)  // 0.80
        #expect(at200ms > 0.98)
        #expect(smoother.isSettled)
        #expect(smoother.value == 1)
    }

    @Test func splittingATimeStepChangesNothing() {
        var one = LevelSmoother(value: 0.2, mode: .spring(omega: 30))
        var many = one
        one.retarget(0.9)
        many.retarget(0.9)
        one.advance(by: 0.1)
        for _ in 0..<12 { many.advance(by: 0.1 / 12) }
        #expect(abs(one.value - many.value) < 1e-9)
        #expect(abs(one.velocity - many.velocity) < 1e-9)
    }

    @Test func aJitteryTargetStillGlides() {
        var smoother = LevelSmoother(value: 0.5, mode: .spring(omega: 30))
        var raw = 0.5
        var values: [Double] = []
        for frame in 0..<120 {
            raw += 0.002 + (frame.isMultiple(of: 2) ? 0.004 : -0.004)  // rising, with a +-0.4 % shake
            smoother.retarget(raw)
            values.append(smoother.advance(by: 1.0 / 120))
        }
        let steps = zip(values, values.dropFirst()).map { $1 - $0 }
        #expect(steps.allSatisfy { $0 > 0 })  // never turns back
        #expect((steps.max() ?? 0) - (steps.min() ?? 0) < 0.004)  // far smoother than the +-0.006 input
    }

    @Test func theTargetAndValueStayInRange() {
        var smoother = LevelSmoother(value: 0.5, mode: .spring(omega: 30), range: 0.02...1)
        smoother.retarget(1.7)
        #expect(smoother.target == 1)
        smoother.retarget(-3)
        #expect(smoother.target == 0.02)
        for _ in 0..<240 { #expect(smoother.advance(by: 1.0 / 120) >= 0.02) }
        #expect(smoother.value == 0.02)
    }

    @Test func snapJumpsAtOnce() {
        var smoother = LevelSmoother(value: 0, mode: .spring(omega: 30))
        smoother.retarget(1)
        smoother.advance(by: 0.05)
        smoother.snap(to: 0.3)
        #expect(smoother.value == 0.3)
        #expect(smoother.velocity == 0)
        #expect(smoother.isSettled)
    }

    @Test func aRampReachesItsTargetInExactlyItsDuration() {
        var smoother = LevelSmoother(value: 0.4, mode: .ramp(duration: 0.04))
        smoother.retarget(0.5)
        #expect(abs(smoother.advance(by: 0.02) - 0.45) < 1e-9)
        #expect(smoother.advance(by: 0.02) == 0.5)
        #expect(smoother.isSettled)
    }

    @Test func aRampRetargetedMidwayContinuesFromWhereItIs() {
        var smoother = LevelSmoother(value: 0.4, mode: .ramp(duration: 0.04))
        smoother.retarget(0.5)
        smoother.advance(by: 0.02)  // 0.45
        smoother.retarget(0.55)
        #expect(abs(smoother.advance(by: 0.02) - 0.50) < 1e-9)  // half of 0.45 -> 0.55
        #expect(smoother.advance(by: 0.02) == 0.55)
    }
}
