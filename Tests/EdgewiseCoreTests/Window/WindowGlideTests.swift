import CoreGraphics
import Foundation
import Testing

@testable import EdgewiseCore

@Suite struct WindowGlideTests {
    let start = CGRect(x: 200, y: 150, width: 800, height: 500)
    let end = CGRect(x: 0, y: 0, width: 1440, height: 875)

    @Test func theCurveStartsAtZeroEndsAtOneAndNeverGoesBack() {
        #expect(WindowGlide.progress(at: 0) == 0)
        #expect(WindowGlide.progress(at: WindowGlide.duration) == 1)
        #expect(WindowGlide.progress(at: 5) == 1)
        var last = 0.0
        for k in 1...100 {
            let value = WindowGlide.progress(at: WindowGlide.duration * Double(k) / 100)
            #expect(value >= last)
            #expect(value <= 1)
            last = value
        }
    }

    @Test func theCurveEasesOut() {
        // Most of the way is covered early, and the end is approached slowly.
        #expect(WindowGlide.progress(at: WindowGlide.duration / 2) > 0.8)
        let lastStep = 1 - WindowGlide.progress(at: WindowGlide.duration * 16 / 17)
        let firstStep = WindowGlide.progress(at: WindowGlide.duration / 17)
        #expect(lastStep < firstStep)
    }

    @Test func aGlideHasOneStepPerFrame() {
        #expect(WindowGlide.duration == 0.28)
        #expect(WindowGlide.rate == 60)
        #expect(WindowGlide.steps(from: start, to: end).count == 17)
        #expect(WindowGlide.steps(from: start, to: end, duration: 0.28, rate: 120).count == 34)
        #expect(WindowGlide.steps(from: start, to: end, duration: 0.5, rate: 60).count == 30)
    }

    @Test func theLastStepIsExactlyTheTarget() {
        let steps = WindowGlide.steps(from: start, to: end)
        #expect(steps.last?.frame == end)
        #expect(steps.last?.time == WindowGlide.duration)
        // Odd sizes too: the end is never rounded.
        let odd = CGRect(x: 10.5, y: 3.25, width: 701.5, height: 433.75)
        #expect(WindowGlide.steps(from: start, to: odd).last?.frame == odd)
    }

    @Test func theFirstStepHasMovedFromTheStartButNotFar() {
        let first = WindowGlide.steps(from: start, to: end)[0]
        #expect(first.frame != start)
        #expect(first.time == 1.0 / 60)
        #expect(abs(first.frame.minX - start.minX) < abs(end.minX - start.minX) / 2)
    }

    @Test func everyEdgeMovesOneWayOnly() {
        for (from, to) in [(start, end), (end, start), (start, CGRect(x: 720, y: 0, width: 720, height: 437))] {
            let frames = [from] + WindowGlide.steps(from: from, to: to).map(\.frame)
            for edge in [\CGRect.minX, \CGRect.minY, \CGRect.maxX, \CGRect.maxY] {
                let values = frames.map { $0[keyPath: edge] }
                let rising = to[keyPath: edge] >= from[keyPath: edge]
                for (a, b) in zip(values, values.dropFirst()) {
                    #expect(rising ? b >= a : b <= a)
                }
            }
        }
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
