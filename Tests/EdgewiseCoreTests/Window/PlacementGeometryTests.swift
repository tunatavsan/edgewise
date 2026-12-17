import CoreGraphics
import Testing

@testable import EdgewiseCore

@Suite struct PlacementGeometryTests {
    // An invented layout: a 1440 x 900 primary display at the origin, a larger display to its left whose top lies
    // above the primary's, and a small one above.
    let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let left = CGRect(x: -2560, y: -200, width: 2560, height: 1440)
    let above = CGRect(x: 100, y: 900, width: 1280, height: 720)

    @Test func halvesSplitTheAreaAndFillIsTheArea() {
        let area = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let targets = PlacementGeometry.targets(in: area)
        #expect(targets == [
            CGRect(x: 0, y: 0, width: 720, height: 875), area, CGRect(x: 720, y: 0, width: 720, height: 875),
        ])
    }

    @Test func anAreaBesideTheDockKeepsItsOrigin() {
        let area = CGRect(x: 80, y: 25, width: 1360, height: 850)
        let targets = PlacementGeometry.targets(in: area)
        #expect(targets[0] == CGRect(x: 80, y: 25, width: 680, height: 850))
        #expect(targets[2] == CGRect(x: 760, y: 25, width: 680, height: 850))
    }

    @Test func anOddWidthLeavesNoGapBetweenTheHalves() {
        let targets = PlacementGeometry.targets(in: CGRect(x: 10, y: 0, width: 1001, height: 600))
        #expect(targets[0].maxX == targets[2].minX)
        #expect(targets[2].maxX == 1011)
        #expect(targets[0].width + targets[2].width == 1001)
    }

    // MARK: Layouts

    /// An invented 1800 x 1130 visible frame, as under a notch with the Dock hidden.
    let wide = CGRect(x: 0, y: 0, width: 1800, height: 1130)

    private func target(_ layout: WindowLayout, _ area: CGRect, gap: CGFloat = 0, window: CGSize? = nil) -> CGRect {
        PlacementGeometry.target(for: layout, in: area, gap: gap, window: window)
    }

    @Test func thirdsAndTwoThirdsSplitTheWidth() {
        #expect(target(.leftThird, wide) == CGRect(x: 0, y: 0, width: 600, height: 1130))
        #expect(target(.centerThird, wide) == CGRect(x: 600, y: 0, width: 600, height: 1130))
        #expect(target(.rightThird, wide) == CGRect(x: 1200, y: 0, width: 600, height: 1130))
        #expect(target(.leftTwoThirds, wide) == CGRect(x: 0, y: 0, width: 1200, height: 1130))
        #expect(target(.rightTwoThirds, wide) == CGRect(x: 600, y: 0, width: 1200, height: 1130))
    }

    @Test func anOddWidthLeavesNoGapBetweenThirds() {
        let area = CGRect(x: 10, y: 0, width: 1001, height: 600)
        let left = target(.leftThird, area)
        let middle = target(.centerThird, area)
        let right = target(.rightThird, area)
        #expect(left.width == 333 && middle.width == 333 && right.width == 335)
        #expect(left.maxX == middle.minX && middle.maxX == right.minX && right.maxX == area.maxX)
        // Two thirds and the third beside them tile the area exactly, both ways round.
        #expect(target(.leftTwoThirds, area).maxX == right.minX)
        #expect(target(.rightTwoThirds, area).minX == left.maxX)
        #expect(target(.rightTwoThirds, area).maxX == area.maxX)
    }

    @Test func marginsKeepTheGapFromTheEdgesAndBetweenTiles() {
        let area = CGRect(x: 0, y: 25, width: 1440, height: 850)
        #expect(target(.fill, area, gap: 8) == CGRect(x: 8, y: 33, width: 1424, height: 834))
        let left = target(.leftHalf, area, gap: 8)
        let right = target(.rightHalf, area, gap: 8)
        #expect(left == CGRect(x: 8, y: 33, width: 708, height: 834))
        #expect(right.minX - left.maxX == 8)
        #expect(right.maxX == area.maxX - 8)
        let twoThirds = target(.leftTwoThirds, area, gap: 8)
        let third = target(.rightThird, area, gap: 8)
        #expect(third.minX - twoThirds.maxX == 8)
        #expect(third.maxX == area.maxX - 8)
        #expect(target(.leftThird, area, gap: 8).minX == 8)
        #expect(target(.centerThird, area, gap: 8).minX - target(.leftThird, area, gap: 8).maxX == 8)
    }

    @Test func aMarginTooLargeForTheAreaIsCapped() {
        let area = CGRect(x: 0, y: 0, width: 800, height: 600)
        // An eighth of the shorter side at most.
        #expect(target(.fill, area, gap: 1000) == area.insetBy(dx: 75, dy: 75))
        #expect(target(.fill, area, gap: -5) == area)
    }

    @Test func topAndBottomHalvesFollowAppKitsUpwardY() {
        let area = CGRect(x: 0, y: 25, width: 1440, height: 851)
        let bottom = target(.bottomHalf, area)
        let top = target(.topHalf, area)
        #expect(bottom == CGRect(x: 0, y: 25, width: 1440, height: 425))
        #expect(top == CGRect(x: 0, y: 450, width: 1440, height: 426))
        #expect(top.maxY == area.maxY)
        let gapped = (target(.bottomHalf, area, gap: 8), target(.topHalf, area, gap: 8))
        #expect(gapped.1.minY - gapped.0.maxY == 8)
    }

    @Test func quartersAreAHalfColumnAndAHalfRow() {
        let area = CGRect(x: 0, y: 0, width: 1440, height: 900)
        #expect(target(.topLeft, area) == CGRect(x: 0, y: 450, width: 720, height: 450))
        #expect(target(.topRight, area) == CGRect(x: 720, y: 450, width: 720, height: 450))
        #expect(target(.bottomLeft, area) == CGRect(x: 0, y: 0, width: 720, height: 450))
        #expect(target(.bottomRight, area) == CGRect(x: 720, y: 0, width: 720, height: 450))
        let topLeft = target(.topLeft, area, gap: 8)
        let bottomRight = target(.bottomRight, area, gap: 8)
        #expect(topLeft.minX == 8 && topLeft.maxY == 892)
        #expect(bottomRight.minX - topLeft.maxX == 8 && topLeft.minY - bottomRight.maxY == 8)
        #expect(bottomRight.maxX == 1432 && bottomRight.minY == 8)
    }

    @Test func centerTakesSixtyBySeventyFivePercentInTheMiddle() {
        #expect(target(.center, wide) == CGRect(x: 360, y: 141, width: 1080, height: 847))
        // Margins do not change it: it is inside them already.
        #expect(target(.center, wide, gap: 8) == target(.center, wide))
    }

    @Test func centerKeepsTheWindowsOwnSizeWhereItIsSmaller() {
        #expect(target(.center, wide, window: CGSize(width: 500, height: 400)) == CGRect(x: 650, y: 365, width: 500, height: 400))
        // Wider than the share, shorter than it: each direction on its own.
        let mixed = target(.center, wide, window: CGSize(width: 1700, height: 301))
        #expect(mixed == CGRect(x: 360, y: 414, width: 1080, height: 301))
        // An unknown or empty size counts as none.
        #expect(target(.center, wide, window: .zero) == target(.center, wide))
    }

    // MARK: A size the app keeps

    @Test func aSmallerSizeIsCentredInTheTarget() {
        // Terminal-like size increments: a little narrower and shorter than asked.
        let left = CGRect(x: 0, y: 0, width: 900, height: 1130)
        #expect(PlacementGeometry.fitted(CGSize(width: 891, height: 1122), to: left, in: wide)
            == CGRect(x: 5, y: 4, width: 891, height: 1122))
    }

    @Test func aLargerSizeStaysOnScreen() {
        // A minimum width above a third: centred on the third, then pulled back inside the visible frame.
        let leftThird = CGRect(x: 0, y: 0, width: 600, height: 1130)
        let rightThird = CGRect(x: 1200, y: 0, width: 600, height: 1130)
        let size = CGSize(width: 700, height: 1130)
        #expect(PlacementGeometry.fitted(size, to: leftThird, in: wide) == CGRect(x: 0, y: 0, width: 700, height: 1130))
        #expect(PlacementGeometry.fitted(size, to: rightThird, in: wide).maxX == wide.maxX)
        // Still centred on the target when there is room.
        let middle = CGRect(x: 600, y: 0, width: 600, height: 1130)
        #expect(PlacementGeometry.fitted(size, to: middle, in: wide).midX == middle.midX)
    }

    @Test func aSizeLargerThanTheScreenKeepsItsTitleBarOnScreen() {
        let area = CGRect(x: 0, y: 25, width: 1440, height: 850)
        let fitted = PlacementGeometry.fitted(CGSize(width: 1600, height: 900), to: area, in: area)
        #expect(fitted.minX == area.minX)
        #expect(fitted.maxY == area.maxY)
    }

    @Test func framesMatchWithinTheTolerance() {
        let frame = CGRect(x: 100, y: 100, width: 800, height: 600)
        #expect(PlacementGeometry.matches(frame, frame.offsetBy(dx: 2, dy: -2), tolerance: 2))
        #expect(!PlacementGeometry.matches(frame, frame.offsetBy(dx: 3, dy: 0), tolerance: 2))
        #expect(!PlacementGeometry.matches(frame, frame.insetBy(dx: 0, dy: -1.5), tolerance: 1))
    }

    // MARK: Screens and coordinates

    @Test func aWindowBelongsToTheScreenItOverlapsMost() {
        let screens = [primary, left, above]
        #expect(PlacementGeometry.screenIndex(holding: CGRect(x: 200, y: 200, width: 600, height: 400), in: screens) == 0)
        #expect(PlacementGeometry.screenIndex(holding: CGRect(x: -1200, y: 100, width: 600, height: 400), in: screens) == 1)
        #expect(PlacementGeometry.screenIndex(holding: CGRect(x: 300, y: 1000, width: 600, height: 400), in: screens) == 2)
        // Straddling two screens: the larger share wins.
        #expect(PlacementGeometry.screenIndex(holding: CGRect(x: -100, y: 100, width: 600, height: 400), in: screens) == 0)
        #expect(PlacementGeometry.screenIndex(holding: CGRect(x: -500, y: 100, width: 600, height: 400), in: screens) == 1)
    }

    @Test func aWindowOnNoScreenGoesToTheNearest() {
        let screens = [primary, left]
        #expect(PlacementGeometry.screenIndex(holding: CGRect(x: 5000, y: 0, width: 100, height: 100), in: screens) == 0)
        #expect(PlacementGeometry.screenIndex(holding: CGRect(x: -9000, y: 0, width: 100, height: 100), in: screens) == 1)
        #expect(PlacementGeometry.screenIndex(holding: .zero, in: []) == nil)
    }

    @Test func accessibilityMeasuresDownFromThePrimaryDisplaysTop() {
        // The bottom-left 400 x 300 corner of the primary display, in AppKit's terms.
        let window = CGRect(x: 0, y: 0, width: 400, height: 300)
        let ax = PlacementGeometry.accessibilityRect(fromAppKit: window, primary: primary)
        #expect(ax == CGRect(x: 0, y: 600, width: 400, height: 300))
        // The top of the primary display is y 0.
        let top = CGRect(x: 50, y: 600, width: 400, height: 300)
        #expect(PlacementGeometry.accessibilityRect(fromAppKit: top, primary: primary).minY == 0)
    }

    @Test func aDisplayAboveThePrimaryHasNegativeAccessibilityY() {
        let ax = PlacementGeometry.accessibilityRect(fromAppKit: above, primary: primary)
        #expect(ax == CGRect(x: 100, y: -720, width: 1280, height: 720))
    }

    @Test func aDisplayBesideTheTopKeepsItsOffset() {
        // The left display reaches 340 points above the primary's top edge and 200 below its bottom edge.
        let ax = PlacementGeometry.accessibilityRect(fromAppKit: left, primary: primary)
        #expect(ax == CGRect(x: -2560, y: -340, width: 2560, height: 1440))
    }

    @Test func aPrimaryDisplayNotAtTheOriginIsMeasuredFromItsOwnTop() {
        let shifted = CGRect(x: 40, y: 30, width: 1440, height: 900)
        let ax = PlacementGeometry.accessibilityRect(fromAppKit: CGRect(x: 40, y: 30, width: 100, height: 100), primary: shifted)
        #expect(ax.minY == 800)
        #expect(ax.minX == 40)
    }

    @Test func theConversionRoundTrips() {
        for screen in [primary, left, above] {
            let ax = PlacementGeometry.accessibilityRect(fromAppKit: screen, primary: primary)
            #expect(PlacementGeometry.appKitRect(fromAccessibility: ax, primary: primary) == screen)
        }
    }

    @Test func aTargetOnASecondScreenConvertsToItsAccessibilityPlace() {
        let index = PlacementGeometry.screenIndex(holding: CGRect(x: -1200, y: 100, width: 600, height: 400), in: [primary, left])
        #expect(index == 1)
        let visible = CGRect(x: -2560, y: -200, width: 2560, height: 1415)  // below the menu bar
        let right = PlacementGeometry.targets(in: visible)[2]
        let ax = PlacementGeometry.accessibilityRect(fromAppKit: right, primary: primary)
        #expect(ax == CGRect(x: -1280, y: -315, width: 1280, height: 1415))
    }

    @Test func theNextDisplayGoesLeftToRightAndRoundAgain() {
        // In array order: the primary in the middle, the larger display to its left, the small one above the primary.
        let screens = [primary, left, above]
        // Reading order: left (-2560), primary (0, its top lower than the one above), above (100).
        #expect(PlacementGeometry.nextScreenIndex(after: 1, in: screens) == 0)
        #expect(PlacementGeometry.nextScreenIndex(after: 0, in: screens) == 2)
        #expect(PlacementGeometry.nextScreenIndex(after: 2, in: screens) == 1)
        #expect(PlacementGeometry.nextScreenIndex(after: 0, in: [primary]) == nil)
        #expect(PlacementGeometry.nextScreenIndex(after: 3, in: screens) == nil)
        // Two sharing a left edge: the upper one first.
        let stacked = [primary, CGRect(x: 0, y: 900, width: 1440, height: 900)]
        #expect(PlacementGeometry.nextScreenIndex(after: 1, in: stacked) == 0)
        #expect(PlacementGeometry.nextScreenIndex(after: 0, in: stacked) == 1)
    }

    @Test func aWindowKeepsItsPlaceAndSizeInProportionOnTheNextDisplay() {
        let from = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let to = CGRect(x: -2560, y: -200, width: 2560, height: 1415)
        // The left half stays the left half, the right half the right half, a centred window centred.
        #expect(
            PlacementGeometry.relocated(CGRect(x: 0, y: 0, width: 720, height: 875), from: from, to: to)
                == CGRect(x: -2560, y: -200, width: 1280, height: 1415))
        #expect(
            PlacementGeometry.relocated(CGRect(x: 720, y: 0, width: 720, height: 875), from: from, to: to)
                == CGRect(x: -1280, y: -200, width: 1280, height: 1415))
        let centred = PlacementGeometry.relocated(CGRect(x: 360, y: 219, width: 720, height: 437), from: from, to: to)
        #expect(abs(centred.midX - to.midX) <= 1)
        #expect(abs(centred.midY - to.midY) <= 1)
        // And back again to where it was.
        #expect(
            PlacementGeometry.relocated(CGRect(x: -1280, y: -200, width: 1280, height: 1415), from: to, to: from)
                == CGRect(x: 720, y: 0, width: 720, height: 875))
    }

    @Test func aWindowHangingOffItsScreenLandsInsideTheNextOne() {
        let from = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let to = CGRect(x: 1440, y: 0, width: 1920, height: 1055)
        let hanging = CGRect(x: -200, y: -100, width: 1800, height: 1000)
        let moved = PlacementGeometry.relocated(hanging, from: from, to: to)
        #expect(to.contains(moved))
        #expect(moved.width == to.width)
        #expect(moved.minX == to.minX)
        #expect(moved.minY == to.minY)
    }
}
