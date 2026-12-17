import Testing

@testable import EdgewiseCore

/// Pushes made slowly enough to count in full.
private let slow = 1.0

@Suite struct BoostDriveTests {
    @Test func aSlideThatRunsIntoTheWallOnlyStretchesALittleAndNeverSnaps() {
        var drive = BoostDrive(armed: false)
        for _ in 0..<100 { _ = drive.push(0.01, dt: slow) }
        #expect(drive.boost == nil)
        #expect(drive.stretch > 0.3 && drive.stretch <= BoostDrive.unarmedStretch)
    }

    @Test func aDeliberatePullFromTheWallStretchesThenSnapsJustInsideTheBoost() {
        var drive = BoostDrive(armed: true)
        #expect(drive.claims(up: 0.01, levelAtTop: true))
        #expect(!drive.claims(up: 0.01, levelAtTop: false))
        let steps = 24
        let step = BoostDrive.snapPull / Double(steps)
        var crossed = 0
        for _ in 0..<(steps - 1) {
            if case .stretching(true) = drive.push(step, dt: slow) { crossed += 1 }
        }
        #expect(drive.boost == nil)
        #expect(drive.stretch > 0.9 && drive.stretch < 1)
        #expect(crossed == 1)
        #expect(drive.push(step, dt: slow) == .snapped)
        #expect(abs((drive.boost ?? 0) - BoostDrive.snapLanding) < 1e-6)
        #expect(drive.stretch == 0)
    }

    @Test func aFlickBarelyPullsAndNeverSnaps() {
        var drive = BoostDrive(armed: true)
        // The whole snap distance in 40 ms: far too fast to count.
        for _ in 0..<5 { _ = drive.push(BoostDrive.snapPull / 5, dt: 0.008) }
        #expect(drive.boost == nil)
        #expect(drive.pull < BoostDrive.snapPull / 2)
    }

    @Test func letGoOfAPullHandsTheRestBack() {
        var drive = BoostDrive(armed: true)
        _ = drive.push(0.03, dt: slow)
        guard case .released(let rest, false) = drive.push(-0.05) else {
            Issue.record("expected the pull to let go")
            return
        }
        #expect(abs(rest + 0.02) < 1e-9)
        #expect(drive.pull == 0)
    }

    @Test func aSlowFingerSettlesOnADetentHoldsAndCarriesOn() {
        var drive = BoostDrive(boost: 0, armed: true)
        drive.detents = [0, 0.3]
        var outcomes: [BoostDrive.Outcome] = []
        for _ in 0..<40 { outcomes.append(drive.push(0.01, dt: 0.05)) }  // 0.2 heights per second
        #expect(outcomes.contains(.caught))
        let holding = outcomes.filter { $0 == .holding }.count
        #expect(holding >= 5 && holding <= 6)  // 0.06 heights of travel at 0.01 a push
        #expect((drive.boost ?? 0) > 0.3)
    }

    @Test func aFastFingerPassesDetents() {
        var drive = BoostDrive(boost: 0, armed: true)
        drive.detents = [0, 0.3]
        var outcomes: [BoostDrive.Outcome] = []
        for _ in 0..<30 { outcomes.append(drive.push(0.03, dt: 0.008)) }  // 3.75 heights per second
        #expect(!outcomes.contains(.caught))
        #expect((drive.boost ?? 0) > 0.3)
    }

    @Test func boostClimbsToThePeakAndALeisurelyDropHoldsAtTheBottomFirst() {
        var drive = BoostDrive(boost: 0.9, armed: true)
        drive.detents = [0]
        var peaked = false
        for _ in 0..<20 where !peaked { peaked = drive.push(0.02, dt: slow) == .reachedPeak }
        #expect(peaked)
        #expect(drive.boost == 1)

        drive.set(boost: 0.05)
        var outcomes: [BoostDrive.Outcome] = []
        for _ in 0..<20 where drive.boost != nil { outcomes.append(drive.push(-0.01, dt: 0.05)) }
        #expect(outcomes.contains(.caught))
        #expect(outcomes.contains(.holding))
        guard case .released(_, true) = outcomes.last else {
            Issue.record("expected the boost to drop, got \(String(describing: outcomes.last))")
            return
        }
        #expect(drive.boost == nil)
    }

    @Test func aQuickDropLeavesTheBoostWithoutHolding() {
        var drive = BoostDrive(boost: 0.3, armed: true)
        drive.detents = [0]
        var outcomes: [BoostDrive.Outcome] = []
        for _ in 0..<20 where drive.boost != nil { outcomes.append(drive.push(-0.03, dt: 0.008)) }
        #expect(!outcomes.contains(.caught))
        guard case .released(let rest, true) = outcomes.last else {
            Issue.record("expected a drop, got \(String(describing: outcomes.last))")
            return
        }
        #expect(rest < 0)
    }

    @Test func aFlickClimbsTheBoostSlowerThanADeliberatePush() {
        var fast = BoostDrive(boost: 0, armed: true)
        var steady = BoostDrive(boost: 0, armed: true)
        for _ in 0..<5 { _ = fast.push(0.04, dt: 0.008) }  // 5 heights per second
        for _ in 0..<20 { _ = steady.push(0.01, dt: 0.05) }  // 0.2 heights per second, the same distance
        #expect((fast.boost ?? 0) < (steady.boost ?? 0) * 0.75)
    }

    @Test func liftingRelaxesAPullButKeepsABoost() {
        var drive = BoostDrive(armed: true)
        _ = drive.push(0.05, dt: slow)
        drive.relax()
        #expect(drive.stretch == 0)
        drive.set(boost: 0.4)
        drive.relax()
        #expect(drive.boost == 0.4)
    }
}

@Suite struct BoostPeakTests {
    @Test func aFingerRestingAtThePeakTicksOnceNotOnEveryJitter() {
        var drive = BoostDrive(armed: true)
        drive.set(boost: 0.99)
        var peaks = 0
        for index in 0..<60 {
            // Up to the peak, then ±0.02 mm of jitter in place.
            let up = index == 0 ? 0.5 : (index.isMultiple(of: 2) ? 0.0003 : -0.0003)
            if drive.push(up, dt: slow) == .reachedPeak { peaks += 1 }
        }
        #expect(peaks == 1)
        // Down well below the peak and back up: it ticks again.
        _ = drive.push(-0.2, dt: slow)
        var again = false
        for _ in 0..<40 where drive.push(0.05, dt: slow) == .reachedPeak { again = true }
        #expect(again)
    }
}
