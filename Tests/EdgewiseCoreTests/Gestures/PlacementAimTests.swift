import Foundation
import Testing

@testable import EdgewiseCore

/// The top edge in window placement: the finger rests until armed, then aims in two directions anywhere on the pad.
@Suite struct PlacementAimTests {
    private let top = 0.95

    private var placement: GestureConfiguration {
        var configuration = GestureConfiguration()
        configuration.top.mode = .windowPlacement
        return configuration
    }

    private func scrubs(_ rig: Rig) -> [ScrubEvent] {
        rig.events.compactMap { if case .scrub(let event) = $0 { event } else { nil } }
    }

    private func aims(_ rig: Rig) -> [(x: Double, y: Double)] {
        scrubs(rig).compactMap { if case .aimed(let x, let y) = $0 { (x, y) } else { nil } }
    }

    @Test func holdingAndLiftingCommitsTheMiddle() {
        var rig = Rig(placement)
        rig.touch(rest(0.5, top, milliseconds: 300))
        #expect(scrubs(rig) == [.armed, .began, .ended])
        #expect(rig.drain().first { $0.kind == .topScrub }?.accepted == true)
    }

    @Test func itBeginsAndClaimsTheFingerAsSoonAsItIsArmed() {
        var rig = Rig(placement)
        for (x, y) in rest(0.5, top, milliseconds: 240) { rig.frame([Contact(id: 3, x: x, y: y, size: 0.8)]) }
        #expect(scrubs(rig) == [.armed, .began])
        #expect(rig.pipeline.claimedContactID == 3)
    }

    @Test func aimingReportsTravelRightAndUp() {
        var rig = Rig(placement)
        rig.touch(rest(0.5, top, milliseconds: 240) + stroke(from: (0.5, top), to: (0.5 + wide(10), top + high(2)), steps: 5))
        guard let last = aims(rig).last else {
            Issue.record("no aimed event")
            return
        }
        #expect(abs(last.x - 10) < 0.01)
        #expect(abs(last.y - 2) < 0.01)
        #expect(scrubs(rig).last == .ended)
    }

    @Test func theFingerIsFollowedDownThePadWithoutDropping() {
        var rig = Rig(placement)
        // 40 mm down and 20 mm left: far below the strip, where a sideways scrub would have dropped.
        rig.touch(
            rest(0.5, top, milliseconds: 240)
                + stroke(from: (0.5, top), to: (0.5 - wide(20), top - high(40)), steps: 20))
        #expect(!scrubs(rig).contains(.cancelled))
        #expect(scrubs(rig).last == .ended)
        guard let last = aims(rig).last else {
            Issue.record("no aimed event")
            return
        }
        #expect(abs(last.x + 20) < 0.01)
        #expect(abs(last.y + 40) < 0.01)
        #expect(PlacementPad.choice(displacement: CGVector(dx: last.x, dy: last.y)) == .bottomLeft)
    }

    @Test func aSecondFingerCancels() {
        var rig = Rig(placement)
        for (x, y) in rest(0.5, top, milliseconds: 240) { rig.frame([Contact(id: 1, x: x, y: y, size: 0.8)]) }
        rig.frame([Contact(id: 1, x: 0.5, y: top - high(5), size: 0.8), Contact(id: 2, x: 0.3, y: 0.7, size: 0.8)])
        #expect(scrubs(rig).last == .cancelled)
        #expect(!scrubs(rig).contains(.ended))
    }

    @Test func aClickCancels() {
        var rig = Rig(placement)
        for (x, y) in rest(0.5, top, milliseconds: 240) { rig.frame([Contact(id: 1, x: x, y: y, size: 0.8)]) }
        rig.frame([Contact(id: 1, x: 0.5, y: top, size: 0.8)], button: true)
        #expect(scrubs(rig) == [.armed, .began, .cancelled])
    }

    @Test func restingInTheMiddleTooLongCancels() {
        var rig = Rig(placement)
        rig.touch(rest(0.5, top, milliseconds: 200 + 1600))
        #expect(scrubs(rig) == [.armed, .began, .cancelled])
        #expect(rig.drain().first { $0.kind == .topScrub }?.reason == "late")
    }

    @Test func aFingerThatAimedAwayMayTakeItsTime() {
        var rig = Rig(placement)
        // Points right, comes back to the middle, and stays there for two seconds before lifting.
        let path =
            rest(0.5, top, milliseconds: 240) + stroke(from: (0.5, top), to: (0.5 + wide(8), top), steps: 4)
            + stroke(from: (0.5 + wide(8), top), to: (0.5, top), steps: 4) + rest(0.5, top, milliseconds: 2000)
        rig.touch(path)
        #expect(!scrubs(rig).contains(.cancelled))
        #expect(scrubs(rig).last == .ended)
    }

    @Test func aFingerMovingBeforeItRestedStillDoesNothing() {
        var rig = Rig(placement)
        rig.touch(rest(0.5, top, milliseconds: 40) + stroke(from: (0.5, top), to: (0.5, top - high(30)), steps: 10))
        #expect(scrubs(rig).isEmpty)
        #expect(rig.drain().first { $0.kind == .topScrub }?.reason == "hurried")
    }

    @Test func aFingerRestingAtTheTopOfAnEdgeCanStillSlideIt() {
        var rig = Rig(placement)
        rig.touch(rest(0.02, 0.97, milliseconds: 240) + stroke(from: (0.02, 0.97), to: (0.02, 0.6), steps: 20))
        #expect(scrubs(rig) == [.armed, .cancelled])
        #expect(rig.events.contains(.edge(.began(.left))))
    }

    @Test func aFingerRestingAtTheTopOfAnEdgeAimsOnceItMovesAcross() {
        var rig = Rig(placement)
        rig.touch(rest(0.02, 0.97, milliseconds: 240) + stroke(from: (0.02, 0.97), to: (0.02 + wide(12), 0.97), steps: 6))
        #expect(scrubs(rig).first == .armed)
        #expect(scrubs(rig).contains(.began))
        #expect(scrubs(rig).last == .ended)
        #expect(!rig.events.contains { if case .edge(.began) = $0 { true } else { false } })
    }

    @Test func aFingerRestingAtTheTopOfAnEdgeAndLiftedChoosesTheMiddle() {
        var rig = Rig(placement)
        rig.touch(rest(0.02, 0.97, milliseconds: 300))
        #expect(scrubs(rig) == [.armed, .began, .ended])
    }

    @Test func theStripModesStillSlideSideways() {
        var rig = Rig()
        rig.touch(rest(0.5, top, milliseconds: 300))
        #expect(scrubs(rig) == [.armed, .cancelled])
        #expect(aims(rig).isEmpty)
    }
}
