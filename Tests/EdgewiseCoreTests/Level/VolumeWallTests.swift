import Testing

@testable import EdgewiseCore

@Suite struct VolumeWallTests {
    @Test func claimsOnlyAtTheCeilingGoingUpOrWhilePulling() {
        var wall = VolumeWall()
        #expect(!wall.claims(up: 0.01, level: 0.9, ceiling: 1))
        #expect(wall.claims(up: 0.01, level: 1, ceiling: 1))
        #expect(!wall.claims(up: -0.01, level: 1, ceiling: 1))
        #expect(wall.claims(up: 0.01, level: 0.7, ceiling: 0.7))
        _ = wall.push(up: 0.02, seconds: 0.008, ceiling: 1)
        #expect(wall.claims(up: -0.01, level: 1, ceiling: 1))
    }

    @Test func theTopOfTheRangeStretchesFully() {
        var wall = VolumeWall()
        var last = 0.0
        for _ in 0..<60 {
            guard case .stretching(let stretch, let cap) = wall.push(up: 0.004, seconds: 0.008, ceiling: 1)
            else { Issue.record("expected stretching"); return }
            #expect(cap == nil)
            #expect(stretch >= last)
            last = stretch
        }
        #expect(last > 0.99)
    }

    @Test func theHeadphoneLimitGivesOnlyALittle() {
        var wall = VolumeWall()
        var last = 0.0
        for _ in 0..<60 {
            guard case .stretching(let stretch, let cap) = wall.push(up: 0.004, seconds: 0.008, ceiling: 0.7)
            else { Issue.record("expected stretching"); return }
            #expect(cap == 0.7)
            last = stretch
        }
        #expect(last <= BoostDrive.unarmedStretch + 1e-9)
        #expect(last > 0.3)
    }

    @Test func aFastPushCountsForLess() {
        var slow = VolumeWall()
        var fast = VolumeWall()
        var flick = VolumeWall()
        _ = slow.push(up: 0.004, seconds: 0.008, ceiling: 1)  // 0.5 per second: counts in full
        _ = fast.push(up: 0.04, seconds: 0.008, ceiling: 1)  // 5 per second: counts as pullSpeed / speed
        _ = flick.push(up: 0.2, seconds: 0.008, ceiling: 1)  // 25 per second: never less than 15 %
        #expect(slow.pull == 0.004)
        #expect(abs(fast.pull - 0.04 * BoostDrive.pullSpeed / 5) < 1e-9)
        #expect(abs(flick.pull - 0.2 * 0.15) < 1e-9)
    }

    @Test func comingBackPastTheWallHandsTheRestToTheLevel() {
        var wall = VolumeWall()
        _ = wall.push(up: 0.004, seconds: 0.008, ceiling: 1)
        let step = wall.push(up: -0.01, seconds: 0.008, ceiling: 1)
        guard case .released(let rest) = step else { Issue.record("expected release, got \(step)"); return }
        #expect(abs(rest - -0.006) < 1e-12)
        #expect(wall.pull == 0)
    }
}
