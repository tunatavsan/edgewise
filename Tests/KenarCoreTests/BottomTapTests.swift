import Foundation
import Testing

@testable import KenarCore

/// One finger held at the given points, 8 ms a frame, then lifted.
private func touch(
    _ tap: inout BottomTap, _ points: [(Double, Double)], start: Double = 0, id: Int = 1, extra: [Contact] = [],
    sinceKey: Double = .infinity, button: Bool = false
) -> TapVerdict? {
    var time = start
    for (x, y) in points {
        let contacts = [Contact(id: id, x: x, y: y, size: 0.8)] + extra
        _ = tap.feed(Frame(time: time, contacts: contacts, buttonDown: button, sinceKeyPress: sinceKey))
        time += 8
    }
    return tap.feed(Frame(time: time, contacts: extra, sinceKeyPress: sinceKey))
}

private func still(_ x: Double, _ y: Double = 0.04, frames: Int = 10) -> [(Double, Double)] {
    Array(repeating: (x, y), count: frames)
}

@Suite struct BottomTapTests {
    @Test func aTapIsDecidedOnItsFirstLiftingFrameAndItsOwnClickDoesNotSpoilIt() {
        var tap = BottomTap()
        for index in 0..<8 {
            _ = tap.feed(Frame(time: Double(index) * 8, contacts: [Contact(id: 1, x: 0.5, y: 0.04, size: 0.8)]))
        }
        // The finger leaves; macOS's own click of the tap arrives in the same frame.
        let lifting = Contact(id: 1, x: 0.5, y: 0.04, size: 0.8, lifting: true)
        let verdict = tap.feed(Frame(time: 64, contacts: [lifting], buttonDown: true))
        #expect(verdict?.zone == .middle)
        #expect(verdict?.rejection == nil)
        #expect(!tap.isHoldingTap)
        // The lingering frames after it start nothing.
        #expect(tap.feed(Frame(time: 72, contacts: [lifting], buttonDown: true)) == nil)
        #expect(tap.feed(Frame(time: 80, contacts: [])) == nil)
    }

    @Test func aFingerLandingAsTheTapLiftsMakesItNoTap() {
        var tap = BottomTap()
        for index in 0..<8 {
            _ = tap.feed(Frame(time: Double(index) * 8, contacts: [Contact(id: 1, x: 0.5, y: 0.04, size: 0.8)]))
        }
        #expect(tap.feed(Frame(time: 64, contacts: [Contact(id: 2, x: 0.5, y: 0.5, size: 0.8)])) == nil)
    }

    @Test func anotherFingerStillLeavingDoesNotStopATapStarting() {
        var tap = BottomTap()
        let leaving = Contact(id: 9, x: 0.2, y: 0.6, size: 0.8, lifting: true)
        _ = tap.feed(Frame(time: 0, contacts: [leaving, Contact(id: 1, x: 0.5, y: 0.04, size: 0.8)]))
        for index in 1..<6 {
            _ = tap.feed(Frame(time: Double(index) * 8, contacts: [Contact(id: 1, x: 0.5, y: 0.04, size: 0.8)]))
        }
        #expect(tap.feed(Frame(time: 48, contacts: []))?.zone == .middle)
    }

    @Test func tapsPickTheirThird() {
        var tap = BottomTap()
        #expect(touch(&tap, still(0.15))?.zone == .left)
        #expect(touch(&tap, still(0.5), start: 1000)?.zone == .middle)
        #expect(touch(&tap, still(0.85), start: 2000)?.zone == .right)
        #expect(touch(&tap, still(0.85), start: 3000)?.rejection == nil)
    }

    @Test func aTapHigherUpIsNotOne() {
        var tap = BottomTap()
        #expect(touch(&tap, still(0.5, 0.3)) == nil)
    }

    @Test func aPhysicalPressIsAClickNotATap() {
        var tap = BottomTap()
        #expect(touch(&tap, still(0.5), button: true) == nil)
        // Pressed partway through: still a click.
        var time = 0.0
        for index in 0..<10 {
            _ = tap.feed(
                Frame(time: 1000 + time, contacts: [Contact(id: 2, x: 0.5, y: 0.04, size: 0.8)], buttonDown: index > 4))
            time += 8
        }
        #expect(tap.feed(Frame(time: 1000 + time, contacts: [])) == nil)
    }

    @Test func aLongRestIsNotATap() {
        var tap = BottomTap()
        #expect(touch(&tap, still(0.5, frames: 40)) == nil)
    }

    @Test func aMovingTouchIsNotATap() {
        var tap = BottomTap()
        let path = (0..<10).map { (0.5 + 0.004 * Double($0), 0.04) }
        #expect(touch(&tap, path) == nil)
    }

    @Test func aSecondFingerSpoilsIt() {
        var tap = BottomTap()
        #expect(touch(&tap, still(0.5), extra: [Contact(id: 9, x: 0.5, y: 0.6, size: 0.8)]) == nil)
    }

    @Test func whileTypingATapIsTakenButDoesNotAct() {
        var tap = BottomTap()
        #expect(touch(&tap, still(0.5), sinceKey: 200)?.rejection == .typing)
    }

    @Test func aQuickSecondTapDoesNotUndoTheFirst() {
        var tap = BottomTap()
        #expect(touch(&tap, still(0.5, frames: 4))?.rejection == nil)
        #expect(touch(&tap, still(0.5, frames: 4), start: 150, id: 2)?.rejection == .cooldown)
    }

    @Test func holdingReportsATapInProgress() {
        var tap = BottomTap()
        _ = tap.feed(Frame(time: 0, contacts: [Contact(id: 1, x: 0.5, y: 0.04, size: 0.8)]))
        #expect(tap.isHoldingTap)
        _ = tap.feed(Frame(time: 300, contacts: [Contact(id: 1, x: 0.5, y: 0.04, size: 0.8)]))
        #expect(!tap.isHoldingTap)
    }

    @Test func zonesMapToCommands() {
        let settings = SwipeSettings()
        #expect(settings.command(for: BottomZone.left) == .playPause)
        #expect(settings.command(for: BottomZone.middle) == .playPause)
        #expect(settings.command(for: BottomZone.right) == .playPause)
        #expect(settings.taps)
    }
}

@Suite struct CornerTapTests {
    @Test func aCornerTouchThatDroveAnEdgeSlideIsNoTap() {
        var tap = BottomTap()
        for index in 0..<10 {
            _ = tap.feed(
                Frame(time: Double(index) * 8, contacts: [Contact(id: 1, x: 0.97, y: 0.05, size: 0.8)]),
                sliding: index >= 6)
        }
        #expect(tap.feed(Frame(time: 80, contacts: []), sliding: false) == nil)
    }

    @Test func theSameTouchWithoutASlideIsATap() {
        var tap = BottomTap()
        for index in 0..<10 {
            _ = tap.feed(Frame(time: Double(index) * 8, contacts: [Contact(id: 1, x: 0.97, y: 0.05, size: 0.8)]))
        }
        #expect(tap.feed(Frame(time: 80, contacts: []))?.zone == .right)
    }
}

@Suite struct CornerLiftTests {
    @Test func aCornerTouchWhoseSlideRunsAtItsLiftIsNoTap() {
        var tap = BottomTap()
        for index in 0..<7 {
            _ = tap.feed(Frame(time: Double(index) * 8, contacts: [Contact(id: 1, x: 0.98, y: 0.06, size: 0.8)]))
        }
        let lifting = Contact(id: 1, x: 0.98, y: 0.063, size: 0.8, lifting: true)
        #expect(tap.feed(Frame(time: 56, contacts: [lifting]), sliding: true) == nil)
    }
}
