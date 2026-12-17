import CoreGraphics
import Foundation
import Testing

@testable import EdgewiseCore

@Suite struct WindowGlideTests {
    let start = CGRect(x: 200, y: 150, width: 800, height: 500)
    let end = CGRect(x: 0, y: 0, width: 1440, height: 875)
    /// A 1440 x 875 visible frame with the window in the middle, and the left half of it.
    let area = CGRect(x: 0, y: 0, width: 1440, height: 875)
    let middle = CGRect(x: 320, y: 190, width: 800, height: 500)
    let leftHalf = CGRect(x: 0, y: 0, width: 720, height: 875)

    /// The curve sampled every millisecond of the glide.
    private func samples() -> [(time: Double, value: Double)] {
        (0...500).map { k in
            let time = WindowGlide.duration * Double(k) / 500
            return (time, WindowGlide.progress(at: time))
        }
    }

    @Test func theCurveStartsAtZeroAndEndsAtExactlyOne() {
        #expect(WindowGlide.progress(at: 0) == 0)
        #expect(WindowGlide.progress(at: WindowGlide.duration) == 1)
        #expect(WindowGlide.progress(at: 5) == 1)
        #expect(samples().allSatisfy { $0.value >= 0 })
    }

    @Test func theCurvePassesTheTargetByAboutTwoPercentAndSettlesBack() {
        let peak = samples().max { $0.value < $1.value }!
        #expect(peak.value > 1.01)
        #expect(peak.value < 1.03)
        // It peaks after the middle of the glide and is back within 0.2 % for its last 10 %.
        #expect(peak.time > WindowGlide.duration * 0.5)
        #expect(peak.time < WindowGlide.duration * 0.7)
        let lastTenth = samples().filter { $0.time >= WindowGlide.duration * 0.9 }
        #expect(lastTenth.allSatisfy { abs($0.value - 1) < 0.002 })
        // Once past the peak it only comes back, never below the target.
        let after = samples().filter { $0.time >= peak.time }
        for (a, b) in zip(after, after.dropFirst()) {
            #expect(b.value <= a.value + 1e-12)
            #expect(b.value >= 1 - 1e-9)
        }
    }

    @Test func theCurveRisesUntilItsPeak() {
        let values = samples().map(\.value)
        let peakIndex = values.indices.max { values[$0] < values[$1] }!
        for (a, b) in zip(values[...peakIndex], values[...peakIndex].dropFirst()) { #expect(b >= a) }
    }

    @Test func theCurveStartsAndEndsAtRest() {
        // The first and last frames move far less than the ones in the middle of the approach.
        let frame = 1.0 / WindowGlide.rate
        let first = WindowGlide.progress(at: frame)
        let last = abs(1 - WindowGlide.progress(at: WindowGlide.duration - frame))
        let fastest = (1...29).map { k in
            WindowGlide.progress(at: Double(k + 1) * frame) - WindowGlide.progress(at: Double(k) * frame)
        }.max()!
        #expect(first < fastest / 2)
        #expect(last < 0.001)
    }

    @Test func itIsSlowerThanTheOldGlide() {
        // The old glide reached half its travel in 59 ms and 90 % in 135 ms; this one takes about 89 ms and 174 ms.
        #expect(WindowGlide.duration == 0.5)
        #expect(WindowGlide.progress(at: 0.075) < 0.5)
        #expect(WindowGlide.progress(at: 0.150) < 0.9)
        #expect(WindowGlide.progress(at: 0.250) > 0.99)
    }

    @Test func aGlideHasOneStepPerFrame() {
        #expect(WindowGlide.rate == 60)
        #expect(WindowGlide.slowStepMilliseconds == 40)
        #expect(WindowGlide.steps(from: start, to: end).count == 30)
        #expect(WindowGlide.steps(from: start, to: end, duration: 0.5, rate: 120).count == 60)
        #expect(WindowGlide.steps(from: start, to: end, duration: 0.28, rate: 60).count == 17)
    }

    @Test func theLastStepIsExactlyTheTarget() {
        let steps = WindowGlide.steps(from: start, to: end)
        #expect(steps.last?.frame == end)
        #expect(steps.last?.time == WindowGlide.duration)
        // Odd sizes too: the end is never rounded, clamped or not.
        let odd = CGRect(x: 10.5, y: 3.25, width: 701.5, height: 433.75)
        #expect(WindowGlide.steps(from: start, to: odd).last?.frame == odd)
        #expect(WindowGlide.steps(from: middle, to: leftHalf, within: area).last?.frame == leftHalf)
    }

    @Test func theFirstStepHasMovedFromTheStartButNotFar() {
        let first = WindowGlide.steps(from: start, to: end)[0]
        #expect(first.frame != start)
        #expect(first.time == 1.0 / 60)
        #expect(abs(first.frame.minX - start.minX) < abs(end.minX - start.minX) / 2)
    }

    @Test func everyEdgePassesItsTargetByAtMostTwoPercentOfItsTravel() {
        let targets = [
            end, CGRect(x: 720, y: 0, width: 720, height: 437), CGRect(x: 600, y: 400, width: 300, height: 200),
        ]
        for to in targets {
            let frames = WindowGlide.steps(from: start, to: to).map(\.frame)
            for edge in [\CGRect.minX, \CGRect.minY, \CGRect.maxX, \CGRect.maxY] {
                let from = start[keyPath: edge]
                let target = to[keyPath: edge]
                let allowed = abs(target - from) * 0.02 + 1
                for frame in frames {
                    let value = frame[keyPath: edge]
                    // Never behind the start, never further past the target than the overshoot allows.
                    if target >= from {
                        #expect(value >= from && value <= target + allowed)
                    } else {
                        #expect(value <= from && value >= target - allowed)
                    }
                }
            }
        }
    }

    @Test func withoutAnAreaTheOvershootLeavesTheScreen() {
        // The left half's left edge is the screen's: the spring alone would carry it past.
        let frames = WindowGlide.steps(from: middle, to: leftHalf).map(\.frame)
        #expect(frames.contains { $0.minX < area.minX || $0.minY < area.minY })
    }

    @Test func clampedStepsStayInsideTheVisibleFrame() {
        let targets = [
            leftHalf, area, CGRect(x: 720, y: 0, width: 720, height: 875),
            CGRect(x: 0, y: 437, width: 720, height: 438),
            CGRect(x: 720, y: 0, width: 720, height: 437),
        ]
        for to in targets {
            let frames = WindowGlide.steps(from: middle, to: to, within: area).map(\.frame)
            for frame in frames { #expect(area.contains(frame)) }
            // The edge inside the screen still passes its place and comes back: the overshoot is kept, not flattened.
            if to == leftHalf { #expect(frames.contains { $0.maxX < leftHalf.maxX }) }
        }
    }

    @Test func aClampedEdgeMayGoAsFarOutAsItsStart() {
        // A window that began half off the left of the screen glides in from there instead of jumping in.
        let hanging = CGRect(x: -300, y: 100, width: 800, height: 500)
        let first = WindowGlide.steps(from: hanging, to: leftHalf, within: area)[0].frame
        #expect(first.minX < area.minX)
        #expect(first.minX > hanging.minX)
        let clamped = WindowGlide.clamped(
            CGRect(x: -320, y: -10, width: 2000, height: 1000), from: hanging, to: leftHalf, within: area)
        #expect(clamped == CGRect(x: -300, y: 0, width: 1740, height: 875))
    }

    @Test func stepsAreWholePointsAndTimesRise() {
        let steps = WindowGlide.steps(from: start, to: end)
        for step in steps.dropLast() {
            #expect(step.frame.minX == step.frame.minX.rounded())
            #expect(step.frame.width == step.frame.width.rounded())
        }
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0.time < $1.time })
    }

    @Test func nothingToGlideIsOneStep() {
        #expect(WindowGlide.steps(from: end, to: end) == [WindowGlide.Step(time: 0, frame: end)])
        #expect(WindowGlide.steps(from: start, to: end, duration: 0).count == 1)
    }

    @Test func growingMovesFirstAndShrinkingResizesFirst() {
        #expect(WindowGlide.positionFirst(from: start, to: end))
        #expect(!WindowGlide.positionFirst(from: end, to: start))
    }
}
