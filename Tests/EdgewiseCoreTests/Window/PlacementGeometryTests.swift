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
}
