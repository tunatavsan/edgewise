import Foundation
import Testing

@testable import EdgewiseCore

@Suite struct LevelMapperTests {
    @Test func aSlideOverTheUsableHeightCoversTheWholeRange() {
        var mapper = LevelMapper(start: 0, sensitivity: 1, inverted: false, detentPercent: 0)
        _ = mapper.apply(0.85)
        #expect(abs(mapper.level - 1) < 1e-9)
    }

    @Test func sensitivityScalesTheChange() {
        var mapper = LevelMapper(start: 0.5, sensitivity: 0.5, inverted: false, detentPercent: 0)
        _ = mapper.apply(0.17)
        #expect(abs(mapper.level - 0.6) < 1e-9)
    }

    @Test func invertedMakesDownwardsRaise() {
        var mapper = LevelMapper(start: 0.5, sensitivity: 1, inverted: true, detentPercent: 0)
        _ = mapper.apply(-0.085)
        #expect(abs(mapper.level - 0.6) < 1e-9)
    }

    @Test func theEndsTickOnceAndPushingFurtherIsSilent() {
        var mapper = LevelMapper(start: 0.95, sensitivity: 1, inverted: false, detentPercent: 0)
        #expect(mapper.apply(0.2) == .limit)
        #expect(mapper.level == 1)
        #expect(mapper.apply(0.1) == nil)
        #expect(mapper.apply(-0.01) == nil)
    }

    @Test func tremblingAtAnEndNeverBuzzes() {
        var mapper = LevelMapper(start: 0.9, sensitivity: 1, inverted: false, detentPercent: 0)
        var ticks = 0
        if mapper.apply(0.2) != nil { ticks += 1 }
        for index in 0..<40 where mapper.apply(index.isMultiple(of: 2) ? -0.0002 : 0.0002) != nil {
            ticks += 1
        }
        #expect(ticks == 1)
    }

    @Test func anEndTicksAgainAfterLeavingIt() {
        var mapper = LevelMapper(start: 0.9, sensitivity: 1, inverted: false, detentPercent: 0)
        #expect(mapper.apply(0.2) == .limit)
        _ = mapper.apply(-0.05)
        #expect(mapper.apply(0.1) == .limit)
    }

    @Test func theFloorHolds() {
        var mapper = LevelMapper(start: 0.1, sensitivity: 1, inverted: false, detentPercent: 0, floor: 0.02)
        #expect(mapper.apply(-1) == .limit)
        #expect(mapper.level == 0.02)
    }

    @Test func aLevelBelowTheFloorIsNeverRaisedBySlidingDown() {
        var mapper = LevelMapper(start: 0.05, sensitivity: 1, inverted: false, detentPercent: 0, floor: 0.15)
        #expect(mapper.startLevel == 0.05)
        _ = mapper.apply(-0.1)
        #expect(mapper.level == 0.05)
    }

    @Test func startingAtAnEndDoesNotTickRightAway() {
        var mapper = LevelMapper(start: 1, sensitivity: 1, inverted: false, detentPercent: 0)
        #expect(mapper.apply(0.1) == nil)
    }

    @Test func detentsTickWhenCrossedInEitherDirection() {
        var mapper = LevelMapper(start: 0.48, sensitivity: 1, inverted: false, detentPercent: 10)
        #expect(mapper.apply(0.034) == .detent)  // 0.48 -> 0.52
        #expect(mapper.apply(0.0085) == nil)  // 0.52 -> 0.53
        _ = mapper.apply(0.034)  // 0.53 -> 0.57, far enough to rearm 0.5
        #expect(mapper.apply(-0.068) == .detent)  // 0.57 -> 0.49
    }

    @Test func tremblingOnADetentTicksOnce() {
        var mapper = LevelMapper(start: 0.499, sensitivity: 1, inverted: false, detentPercent: 10)
        var ticks = 0
        for index in 0..<40 where mapper.apply(index.isMultiple(of: 2) ? 0.0017 : -0.0017) != nil {
            ticks += 1
        }
        #expect(ticks == 1)
    }

    @Test func landingExactlyOnADetentTicksOnce() {
        var mapper = LevelMapper(start: 0.25, sensitivity: 1, inverted: false, detentPercent: 10)
        #expect(mapper.apply(0.0425) == .detent)  // 0.25 -> 0.30
        #expect(mapper.apply(0.00085) == nil)  // 0.30 -> 0.301
    }
}

@Suite struct FlickStopTests {
    private func flicked(_ delta: Double, from start: Double = 0.5) -> LevelMapper {
        var mapper = LevelMapper(
            start: start, sensitivity: 1, inverted: false, detentPercent: 0, floor: 0.05,
            acceleration: .brightness, magnet: Magnet(points: [0.3, 0.6, 0.8]))
        for _ in 0..<12 { _ = mapper.apply(delta, dt: 0.008) }
        return mapper
    }

    @Test func aQuickFlickGoesOneStopFromWhereItStarted() {
        let up = flicked(0.02)
        #expect(up.flickStop(from: 0.5, towards: 1) == 0.6)
        #expect(up.flickStop(from: 0.6, towards: 1) == 0.8)
        #expect(up.flickStop(from: 0.8, towards: 1) == 1)
        #expect(up.flickStop(from: 1, towards: 1) == nil)
        let down = flicked(-0.02)
        #expect(down.flickStop(from: 0.5, towards: -1) == 0.3)
        #expect(down.flickStop(from: 0.3, towards: -1) == 0.05)
        #expect(down.flickStop(from: 0.05, towards: -1) == nil)
    }

    @Test func aFingerThatSlowedDownIsNoFlick() {
        #expect(flicked(0.0004).flickStop(from: 0.5, towards: 1) == nil)
    }

    @Test func withoutMagnetPointsThereAreNoStops() {
        var mapper = LevelMapper(
            start: 0.5, sensitivity: 1, inverted: false, detentPercent: 10, acceleration: .brightness)
        for _ in 0..<12 { _ = mapper.apply(0.02, dt: 0.008) }
        #expect(mapper.flickStop(from: 0.5, towards: 1) == nil)
    }
}
