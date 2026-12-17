import Testing

@testable import EdgewiseCore

private let height = 76.8

/// Feeds a stroke of `millimetres` per 8 ms frame for `frames` frames; returns each frame's step.
private func strokeSteps(_ millimetres: Double, frames: Int, firstSeconds: Double = 0.008, enabled: Bool = true)
    -> [FlickHold.Step]
{
    var hold = FlickHold()
    var travel = 0.0
    return (0..<frames).map { index in
        travel += millimetres / height
        let seconds = index == 0 ? firstSeconds : 0.008
        return hold.move(
            distance: millimetres / height, seconds: seconds, age: Double(index) * 8, travel: travel, enabled: enabled)
    }
}

@Suite struct FlickHoldTests {
    @Test func aQuickFlickIsHeldToTheEnd() {
        // 16 mm in 80 ms: the author's quick flick.
        let steps = strokeSteps(1.6, frames: 10)
        #expect(steps.allSatisfy { $0 == .hold })
    }

    @Test func aSlowSlideIsShownOneFrameLate() {
        // 25 mm/s: the first move is held, the second shows both.
        let steps = strokeSteps(0.2, frames: 30)
        #expect(steps[0] == .hold)
        #expect(steps[1] == .release)
        #expect(steps.dropFirst(2).allSatisfy { $0 == .show })
    }

    @Test func aFastLongSwipeIsReleasedWhenItOutgrowsAFlick() {
        // 200 mm/s for 200 ms: past 20 mm by 104 ms.
        let steps = strokeSteps(1.6, frames: 25)
        let release = steps.firstIndex(of: .release)
        #expect(release != nil)
        #expect((release ?? 0) * 8 <= 112)
        #expect(steps.dropFirst((release ?? 0) + 1).allSatisfy { $0 == .show })
    }

    @Test func aFastStrokeThatGoesOnTooLongIsReleased() {
        // 110 mm/s: within 20 mm at 120 ms, then past the 12 mm limit.
        let steps = strokeSteps(0.88, frames: 30)
        #expect(steps.first == .hold)
        let release = steps.firstIndex(of: .release) ?? 99
        #expect(release * 8 > 120 && release * 8 <= 136)
    }

    @Test func aFingerThatRestedThenFlicksShowsNothing() {
        // The first move carries 400 ms of rest; the next ones are fast.
        let steps = strokeSteps(1.6, frames: 8, firstSeconds: 0.4)
        #expect(steps.allSatisfy { $0 == .hold })
    }

    @Test func aReleasedHoldStaysReleased() {
        var hold = FlickHold()
        _ = hold.move(distance: 0.02, seconds: 0.008, age: 0, travel: 0.02, enabled: true)
        hold.release()
        #expect(!hold.holding)
        #expect(hold.move(distance: 0.02, seconds: 0.008, age: 8, travel: 0.04, enabled: true) == .show)
    }

    @Test func nothingIsHeldWhenFlicksAreOff() {
        #expect(strokeSteps(1.6, frames: 10, enabled: false).allSatisfy { $0 == .show })
    }
}
