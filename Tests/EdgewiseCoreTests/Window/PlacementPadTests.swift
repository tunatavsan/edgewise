import CoreGraphics
import Foundation
import Testing

@testable import EdgewiseCore

/// A displacement `millimetres` long at `degrees` (0 right, 90 up) in the choice's scaled space: upward travel is
/// divided by the gain so the scaled vector has exactly this angle and length.
private func aim(_ degrees: Double, _ millimetres: Double, gain: Double = PlacementPad.Tuning().upwardGain) -> CGVector {
    let radians = degrees * .pi / 180
    let dy = sin(radians) * millimetres
    return CGVector(dx: cos(radians) * millimetres, dy: dy > 0 ? dy / gain : dy)
}

private func choice(_ v: CGVector, _ previous: PlacementPad.Choice = .middle) -> PlacementPad.Choice {
    PlacementPad.choice(displacement: v, previous: previous)
}

@Suite struct PlacementPadChoiceTests {
    @Test func theOrderIsTheHUDs() {
        #expect(PlacementPad.Choice.allCases == [
            .middle, .leftHalf, .rightHalf, .topHalf, .bottomHalf, .topLeft, .topRight, .bottomLeft, .bottomRight,
        ])
        #expect(PlacementPad.Choice.allCases.map(\.rawValue) == Array(0..<9))
        #expect(PlacementPad.Choice.middle.layout == nil)
        #expect(PlacementPad.Choice.topLeft.layout == .topLeft)
        #expect(PlacementPad.Choice.bottomHalf.layout == .bottomHalf)
    }

    @Test func stillIsTheMiddle() {
        #expect(choice(.zero) == .middle)
    }

    @Test func insideTheDeadZoneIsTheMiddle() {
        #expect(choice(CGVector(dx: 3.9, dy: 0)) == .middle)
        #expect(choice(CGVector(dx: -3.9, dy: 0)) == .middle)
        #expect(choice(CGVector(dx: 0, dy: -3.9)) == .middle)
        #expect(choice(CGVector(dx: 2.7, dy: -2.7)) == .middle)
    }

    @Test func leavingTheDeadZoneTakesFourMillimetres() {
        #expect(choice(CGVector(dx: 4.0, dy: 0)) == .rightHalf)
        #expect(choice(CGVector(dx: 0, dy: -4.0)) == .bottomHalf)
    }

    @Test func rightIsTheRightHalf() { #expect(choice(CGVector(dx: 10, dy: 0)) == .rightHalf) }
    @Test func leftIsTheLeftHalf() { #expect(choice(CGVector(dx: -10, dy: 0)) == .leftHalf) }
    @Test func upIsTheTopHalf() { #expect(choice(CGVector(dx: 0, dy: 5)) == .topHalf) }
    @Test func downIsTheBottomHalf() { #expect(choice(CGVector(dx: 0, dy: -10)) == .bottomHalf) }
    @Test func upAndRightIsTheTopRightQuarter() { #expect(choice(aim(45, 8)) == .topRight) }
    @Test func upAndLeftIsTheTopLeftQuarter() { #expect(choice(aim(135, 8)) == .topLeft) }
    @Test func downAndLeftIsTheBottomLeftQuarter() { #expect(choice(CGVector(dx: -8, dy: -8)) == .bottomLeft) }
    @Test func downAndRightIsTheBottomRightQuarter() { #expect(choice(CGVector(dx: 8, dy: -8)) == .bottomRight) }

    @Test func sectorsAreFortyFiveDegreesWide() {
        // Just inside each side of the boundary between right (0°) and bottom right (-45°), from the middle.
        #expect(choice(aim(-22, 10)) == .rightHalf)
        #expect(choice(aim(-23, 10)) == .bottomRight)
        #expect(choice(aim(-67, 10)) == .bottomRight)
        #expect(choice(aim(-68, 10)) == .bottomHalf)
        #expect(choice(aim(170, 10)) == .leftHalf)
        #expect(choice(aim(-170, 10)) == .leftHalf)
    }

    @Test func aDirectionIsKeptPastItsBoundary() {
        // From the right half, 7° past the boundary toward the bottom right still reads right.
        #expect(choice(aim(-29.5, 10), .rightHalf) == .rightHalf)
        // 9° past it changes.
        #expect(choice(aim(-31.5, 10), .rightHalf) == .bottomRight)
        // From the bottom right, back across the boundary by 7° still reads bottom right.
        #expect(choice(aim(-15.5, 10), .bottomRight) == .bottomRight)
        #expect(choice(aim(-13.5, 10), .bottomRight) == .rightHalf)
    }

    @Test func theDeadZoneRingHasHysteresis() {
        // Out at 4 mm, back in only below 3 mm.
        #expect(choice(CGVector(dx: 3.5, dy: 0), .middle) == .middle)
        #expect(choice(CGVector(dx: 3.5, dy: 0), .rightHalf) == .rightHalf)
        #expect(choice(CGVector(dx: 3.1, dy: 0), .rightHalf) == .rightHalf)
        #expect(choice(CGVector(dx: 2.9, dy: 0), .rightHalf) == .middle)
    }

    @Test func aJitteringFingerOnTheRingNeverFlickers() {
        var previous = PlacementPad.Choice.middle
        var changes = 0
        // Out to 4.5 mm once, then wobbling between 3.2 and 4.6 mm and ±7° around the right/bottom-right boundary.
        for k in 0..<200 {
            let length = k == 0 ? 4.5 : 3.9 + 0.7 * sin(Double(k))
            let degrees = -22.5 + 7 * sin(Double(k) * 1.7)
            let next = choice(aim(degrees, length), previous)
            if next != previous { changes += 1 }
            previous = next
        }
        #expect(changes == 1)
    }

    @Test func upwardTravelCountsTwice() {
        #expect(PlacementPad.Tuning().upwardGain == 2)
        #expect(choice(CGVector(dx: 0, dy: 2.1)) == .topHalf)
        #expect(choice(CGVector(dx: 0, dy: -2.1)) == .middle)
        #expect(choice(CGVector(dx: 0, dy: 1.9)) == .middle)
        // A top quarter: 1.5 mm up and 3 mm across is 45° once scaled.
        #expect(choice(CGVector(dx: 3, dy: 1.5)) == .topRight)
        #expect(choice(CGVector(dx: -3, dy: 1.5)) == .topLeft)
    }

    @Test func travelToLeaveTheMiddle() {
        #expect(PlacementPad.travelToLeave(upward: true) == 2)
        #expect(PlacementPad.travelToLeave(upward: false) == 4)
    }

    @Test func thePointerIsAShareOfTheDeadZone() {
        #expect(PlacementPad.pointer(displacement: .zero) == .zero)
        #expect(PlacementPad.pointer(displacement: CGVector(dx: 4, dy: 0)) == CGVector(dx: 1, dy: 0))
        #expect(PlacementPad.pointer(displacement: CGVector(dx: -2, dy: 0)) == CGVector(dx: -0.5, dy: 0))
        // Up counts twice, down does not.
        #expect(PlacementPad.pointer(displacement: CGVector(dx: 0, dy: 2)) == CGVector(dx: 0, dy: 1))
        #expect(PlacementPad.pointer(displacement: CGVector(dx: 0, dy: -2)) == CGVector(dx: 0, dy: -0.5))
    }

    @Test func thePointerIsClamped() {
        let far = PlacementPad.pointer(displacement: CGVector(dx: 0, dy: -60))
        #expect(abs(far.dy + 2.5) < 1e-9)
        let diagonal = PlacementPad.pointer(displacement: CGVector(dx: 40, dy: -40))
        #expect(abs(hypot(diagonal.dx, diagonal.dy) - 2.5) < 1e-9)
        #expect(diagonal.dx > 0 && diagonal.dy < 0)
    }

    @Test func aNonFiniteDisplacementKeepsTheChoice() {
        #expect(choice(CGVector(dx: Double.nan, dy: 0), .topLeft) == .topLeft)
    }
}

@Suite struct PlacementPadReachTests {
    let surface = Surface.macBookPro14
    /// The top strip's depth on this pad: 0.18 of 76.8 mm.
    var strip: Double { TopSettings().band * surface.heightMillimetres }

    @Test func theReachAroundAFingerInTheMiddleOfTheStrip() {
        let depth = strip / 2
        let reach = PlacementPad.reach(x: 0.5, y: 1 - depth / surface.heightMillimetres, surface: surface)
        #expect(abs(reach.up - 6.912) < 0.01)
        #expect(abs(reach.down - 69.888) < 0.01)
        #expect(abs(reach.left - 62.4) < 0.01)
        #expect(abs(reach.right - 62.4) < 0.01)
    }

    @Test func everyDirectionIsReachableFromAFingerThreeMillimetresBelowTheEdge() {
        // A finger against the top edge has its centre a few millimetres below it.
        let reach = PlacementPad.reach(x: 0.5, y: 1 - 3 / surface.heightMillimetres, surface: surface)
        let up = reach.up * 0.9
        #expect(up >= PlacementPad.travelToLeave(upward: true))
        #expect(choice(CGVector(dx: 0, dy: up)) == .topHalf)
        #expect(choice(CGVector(dx: up, dy: up)) == .topRight)
        #expect(choice(CGVector(dx: -up, dy: up)) == .topLeft)
        #expect(choice(CGVector(dx: 0, dy: -10)) == .bottomHalf)
        #expect(choice(CGVector(dx: 10, dy: -10)) == .bottomRight)
        #expect(choice(CGVector(dx: -10, dy: 0)) == .leftHalf)
    }

    @Test func withoutTheGainTheTopHalfWouldBeOutOfReach() {
        // The same finger, with upward travel counted once: 2.7 mm up is not enough.
        var plain = PlacementPad.Tuning()
        plain.upwardGain = 1
        #expect(PlacementPad.choice(displacement: CGVector(dx: 0, dy: 2.7), tuning: plain) == .middle)
    }
}

@Suite struct PlacementPadPlanTests {
    // An invented 1440 x 900 display, its visible frame below a 25-point menu bar.
    let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let area = CGRect(x: 0, y: 0, width: 1440, height: 875)
    let window = CGRect(x: 200, y: 150, width: 800, height: 500)

    private func plan(_ window: CGRect, memory: PlacedWindow? = nil, gap: CGFloat = 0) -> PlacementPad.Plan {
        PlacementPad.plan(area: area, gap: gap, window: window, memory: memory, screens: [primary], screen: 0)
    }

    @Test func nineSlotsWithTheDirectionsTargets() {
        let p = plan(window)
        #expect(p.slots.count == 9)
        for choice in PlacementPad.Choice.allCases {
            guard let layout = choice.layout else { continue }
            #expect(p.slots[choice.rawValue].target == PlacementGeometry.target(for: layout, in: area))
            #expect(p.slots[choice.rawValue].layout == layout)
        }
    }

    @Test func aWindowThatDoesNotFillGetsFill() {
        let p = plan(window)
        #expect(p.middle == .fill)
        #expect(p.slots[0].target == area)
        #expect(p.slots[0].restores == false)
    }

    @Test func aFilledWindowWithNothingRememberedGetsCenter() {
        let p = plan(area)
        #expect(p.middle == .center)
        #expect(p.slots[0].layout == .center)
        #expect(p.slots[0].target == PlacementGeometry.target(for: .center, in: area, window: area.size))
    }

    @Test func aWindowEdgewiseFilledGoesBack() {
        let memory = PlacedWindow(original: window, layout: .fill, requested: area, placed: area)
        let p = plan(area, memory: memory)
        #expect(p.middle == .restore)
        #expect(p.slots[0].restores)
        #expect(p.slots[0].target == window)
        #expect(p.forget == false)
    }

    @Test func aWindowEdgewiseHalvedThenFilledGoesBackToTheFirstFrame() {
        // Placed in the left half first, then filled: the memory keeps the frame from before the half.
        let left = PlacementGeometry.target(for: .leftHalf, in: area)
        let first = PlacementStrip.remembering(.leftHalf, kept: nil, before: window, requested: left, result: left)
        #expect(plan(left, memory: first).middle == .fill)
        let second = PlacementStrip.remembering(.fill, kept: first, before: left, requested: area, result: area)
        let p = plan(area, memory: second)
        #expect(p.middle == .restore)
        #expect(p.slots[0].target == window)
    }

    @Test func aWindowTheAppKeptSmallerStillCountsAsFilled() {
        // A terminal at size increments took 1428 x 861, centred, when Edgewise filled the screen.
        let kept = CGRect(x: 6, y: 7, width: 1428, height: 861)
        #expect(plan(kept).middle == .fill)
        let memory = PlacedWindow(original: window, layout: .fill, requested: area, placed: kept)
        #expect(plan(kept, memory: memory).middle == .restore)
    }

    @Test func fillingIsJudgedWithinFourPoints() {
        #expect(plan(area.insetBy(dx: 2, dy: 2)).middle == .center)
        #expect(plan(area.insetBy(dx: 6, dy: 6)).middle == .fill)
    }

    @Test func theFillWithMarginsCountsAsFilled() {
        let withGap = PlacementGeometry.target(for: .fill, in: area, gap: 8)
        #expect(plan(withGap, gap: 8).middle == .center)
        #expect(plan(withGap, gap: 8).slots[0].target == PlacementGeometry.target(for: .center, in: area, gap: 8, window: withGap.size))
    }

    @Test func aWindowMovedByHandIsForgotten() {
        let memory = PlacedWindow(original: window, layout: .fill, requested: area, placed: area)
        // Dragged off the filled frame: the memory no longer holds; the window does not fill, so the middle fills.
        let moved = CGRect(x: 100, y: 100, width: 900, height: 600)
        let p = plan(moved, memory: memory)
        #expect(p.forget)
        #expect(p.middle == .fill)
    }

    @Test func aWindowFilledByHandAfterAnEdgewisePlacementIsCentred() {
        // Edgewise put it in the left half; the user then filled it by hand: the memory no longer holds.
        let left = PlacementGeometry.target(for: .leftHalf, in: area)
        let memory = PlacedWindow(original: window, layout: .leftHalf, requested: left, placed: left)
        let p = plan(area, memory: memory)
        #expect(p.forget)
        #expect(p.middle == .center)
    }
}
