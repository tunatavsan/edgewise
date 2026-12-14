import Foundation
import Testing

@testable import KenarCore

/// Feeds one finger along a path, 8 ms a frame, then lifts it. `points` are (x, y) in pad shares.
private func stroke(
    _ swipe: inout BottomSwipe, _ points: [(Double, Double)], start: Double = 0, id: Int = 1,
    extra: [Contact] = [], sinceKey: Double = .infinity, button: Bool = false, sliding: Bool = false
) -> SwipeVerdict? {
    var time = start
    for (x, y) in points {
        let contacts = [Contact(id: id, x: x, y: y, size: 0.8)] + extra
        if let verdict = swipe.feed(
            Frame(time: time, contacts: contacts, buttonDown: button, sinceKeyPress: sinceKey), sliding: sliding)
        {
            return verdict
        }
        time += 8
    }
    return swipe.feed(Frame(time: time, contacts: extra, sinceKeyPress: sinceKey), sliding: sliding)
}

/// Evenly spaced points from x0 to x1 at height y.
private func line(_ x0: Double, _ x1: Double, y: Double = 0.05, steps: Int = 20) -> [(Double, Double)] {
    (0...steps).map { (x0 + (x1 - x0) * Double($0) / Double(steps), y) }
}

/// Evenly spaced points on a slanted line.
private func slope(from a: (Double, Double), to b: (Double, Double), steps: Int = 20) -> [(Double, Double)] {
    (0...steps).map { step -> (Double, Double) in
        let t = Double(step) / Double(steps)
        let x: Double = a.0 + (b.0 - a.0) * t
        let y: Double = a.1 + (b.1 - a.1) * t
        return (x, y)
    }
}

@Suite struct BottomSwipeTests {
    @Test func aQuickFlickLeftFires() {
        var swipe = BottomSwipe()
        let verdict = stroke(&swipe, line(0.6, 0.35))
        #expect(verdict?.rejection == nil)
        #expect(verdict?.direction == .left)
        #expect((verdict?.travelMillimetres ?? 0) > 25)
    }

    @Test func aFlickRightFires() {
        var swipe = BottomSwipe()
        let verdict = stroke(&swipe, line(0.3, 0.6))
        #expect(verdict?.rejection == nil)
        #expect(verdict?.direction == .right)
    }

    @Test func aPointerMoveThatStopsOnItsTargetDoesNot() {
        var swipe = BottomSwipe()
        let path = line(0.6, 0.35) + Array(repeating: (0.35, 0.05), count: 8)
        #expect(stroke(&swipe, path)?.rejection == .stopped)
    }

    @Test func aTouchThatStartsHigherIsNotFollowed() {
        var swipe = BottomSwipe()
        #expect(stroke(&swipe, line(0.6, 0.35, y: 0.45)) == nil)
    }

    @Test func climbingOffTheEdgeIsRejected() {
        var swipe = BottomSwipe()
        let path = slope(from: (0.6, 0.05), to: (0.35, 0.65))
        #expect(stroke(&swipe, path)?.rejection == .wandered)
    }

    @Test func aDiagonalIsRejected() {
        var swipe = BottomSwipe()
        let path = slope(from: (0.6, 0.02), to: (0.35, 0.17))
        #expect(stroke(&swipe, path)?.rejection == .crooked)
    }

    @Test func aSecondFingerRejects() {
        var swipe = BottomSwipe()
        let thumb = Contact(id: 2, x: 0.5, y: 0.5, size: 0.8)
        // The thumb lands after the flick began, so the flick was followed and then turned down.
        var time = 0.0
        var verdict: SwipeVerdict?
        for (index, point) in line(0.6, 0.35).enumerated() {
            let contacts = [Contact(id: 1, x: point.0, y: point.1, size: 0.8)] + (index > 3 ? [thumb] : [])
            verdict = swipe.feed(Frame(time: time, contacts: contacts), sliding: false) ?? verdict
            time += 8
        }
        verdict = swipe.feed(Frame(time: time, contacts: [thumb]), sliding: false) ?? verdict
        #expect(verdict?.rejection == .secondFinger)
    }

    @Test func typingRejects() {
        var swipe = BottomSwipe()
        #expect(stroke(&swipe, line(0.6, 0.35), sinceKey: 200)?.rejection == .typing)
    }

    @Test func aClickRejects() {
        var swipe = BottomSwipe()
        #expect(stroke(&swipe, line(0.6, 0.35), button: true)?.rejection == .button)
    }

    @Test func measuredShortQuickFlicksAreTaken() {
        // Measured on the author's trackpad: 13 mm in about 110 ms, and 17 mm a little slower.
        var swipe = BottomSwipe()
        let short = stroke(&swipe, line(0.5, 0.605, steps: 12))
        #expect(short?.direction == .right)
        #expect(short?.rejection == nil)
        let longer = stroke(&swipe, line(0.6, 0.465, y: 0.12, steps: 14), start: 2000)
        #expect(longer?.direction == .left)
        #expect(longer?.rejection == nil)
    }

    @Test func aSlowDragIsRejected() {
        var swipe = BottomSwipe()
        #expect(stroke(&swipe, line(0.6, 0.35, steps: 70))?.rejection == .slow)
    }

    @Test func aShortFlickIsRejectedAndATapIsNotReported() {
        var swipe = BottomSwipe()
        // About 7 mm at an ordinary pace: reported, not taken.
        #expect(stroke(&swipe, line(0.6, 0.545, steps: 24))?.rejection == .short)
        #expect(stroke(&swipe, [(0.5, 0.05), (0.5, 0.05)], start: 1000) == nil)
    }

    @Test func aFingerThatCameDownFromAboveIsNotFollowed() {
        var swipe = BottomSwipe()
        // Finger 1 rests high while finger 2 lands; then finger 1 lifts and finger 2 flicks along the bottom.
        _ = swipe.feed(Frame(time: 0, contacts: [Contact(id: 1, x: 0.5, y: 0.6, size: 0.8)]), sliding: false)
        _ = swipe.feed(
            Frame(
                time: 8,
                contacts: [Contact(id: 1, x: 0.5, y: 0.6, size: 0.8), Contact(id: 2, x: 0.6, y: 0.05, size: 0.8)]),
            sliding: false)
        #expect(stroke(&swipe, line(0.6, 0.35), start: 16, id: 2) == nil)
    }

    @Test func aTouchThatDroveASlideIsNotASwipe() {
        var swipe = BottomSwipe()
        #expect(stroke(&swipe, line(0.6, 0.35), sliding: true)?.rejection == .slide)
    }

    @Test func twoFlicksInQuickSuccessionFireOnce() {
        var swipe = BottomSwipe()
        #expect(stroke(&swipe, line(0.6, 0.35))?.rejection == nil)
        #expect(stroke(&swipe, line(0.6, 0.35), start: 250, id: 2)?.rejection == .cooldown)
        #expect(stroke(&swipe, line(0.6, 0.35), start: 900, id: 3)?.rejection == nil)
    }

    @Test func directionFollowsTheSetting() {
        var settings = SwipeSettings()
        #expect(settings.command(for: SwipeDirection.right) == .next)
        #expect(settings.command(for: SwipeDirection.left) == .previous)
        settings.nextOnRight = false
        #expect(settings.command(for: SwipeDirection.left) == .next)
        #expect(settings.command(for: SwipeDirection.right) == .previous)
    }

    @Test func olderSettingsGetSwipesOn() throws {
        let settings = Settings.decode(Data(#"{"enabled":true}"#.utf8))
        #expect(settings.swipe == SwipeSettings())
        #expect(settings.swipe.enabled)
    }

    @Test func aVeryQuickShortFlickIsTaken() {
        var swipe = BottomSwipe()
        // About 7 mm in 64 ms, still fast at the lift: skipping songs in a row.
        let verdict = stroke(&swipe, line(0.6, 0.545, steps: 8))
        #expect(verdict?.rejection == nil)
        #expect(verdict?.direction == .left)
    }

    @Test func aFlickHigherUpThePadFires() {
        var swipe = BottomSwipe()
        let verdict = stroke(&swipe, line(0.45, 0.6, y: 0.26))
        #expect(verdict?.rejection == nil)
        #expect(verdict?.direction == .right)
        #expect(abs((verdict?.startMillimetres ?? 0) - 0.26 * 76.8) < 0.1)
    }

    @Test func aLongPointerStrokeThatLiftsMovingIsNotAFlick() {
        var swipe = BottomSwipe()
        #expect(stroke(&swipe, line(0.2, 0.6, y: 0.2))?.rejection == .long)
    }

    @Test func theZoneFollowsTheSetting() {
        var swipe = BottomSwipe()
        swipe.setZone(0.15)
        #expect(stroke(&swipe, line(0.45, 0.6, y: 0.2)) == nil)
        #expect(stroke(&swipe, line(0.45, 0.6, y: 0.12), start: 1000, id: 2)?.rejection == nil)
    }
}
