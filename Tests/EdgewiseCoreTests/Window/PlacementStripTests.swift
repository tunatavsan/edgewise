import CoreGraphics
import Testing

@testable import EdgewiseCore

@Suite struct PlacementStripTests {
    // An invented 1440 x 900 primary display, its visible frame below a 25-point menu bar, and a second display to its
    // left.
    let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let area = CGRect(x: 0, y: 0, width: 1440, height: 875)
    let left = CGRect(x: -2560, y: -200, width: 2560, height: 1440)
    let window = CGRect(x: 200, y: 150, width: 800, height: 500)

    private var fill: CGRect { PlacementGeometry.target(for: .fill, in: area) }

    private func plan(window: CGRect, memory: PlacedWindow?, screens: [CGRect]? = nil) -> PlacementStrip.Plan {
        PlacementStrip.plan(area: area, gap: 0, window: window, memory: memory, screens: screens ?? [primary], screen: 0)
    }

    // MARK: The strip

    @Test func theStripReadsLeftToRightAndStartsOnFill() {
        #expect(PlacementStrip.standard == [
            .leftThird, .leftHalf, .leftTwoThirds, .fill, .center, .rightTwoThirds, .rightHalf, .rightThird,
        ])
        let start = PlacementStrip.start(of: PlacementStrip.standard)
        #expect(start == 3)
        #expect(ScrubMath.placementStart == start)
        // Without fill, the middle.
        #expect(PlacementStrip.start(of: [.leftHalf, .center, .rightHalf]) == 1)
    }

    @Test func movingLeftNarrowsTowardTheLeftEdgeAndRightTowardTheRight() {
        let targets = plan(window: window, memory: nil).slots.map(\.target)
        // Left of fill: held to the left edge, narrower the further left.
        for index in 0..<3 {
            #expect(targets[index].minX == area.minX)
            #expect(targets[index].width < targets[index + 1].width)
        }
        #expect(targets[3] == area)
        // Right of center: held to the right edge, narrower the further right.
        for index in 5..<8 {
            #expect(targets[index].maxX == area.maxX)
            if index > 5 { #expect(targets[index].width < targets[index - 1].width) }
        }
        // Center sits in the middle.
        #expect(targets[4].midX == area.midX)
    }

    @Test func withoutAMemoryNoSlotRestores() {
        let strip = plan(window: window, memory: nil)
        #expect(strip.slots.count == 8)
        #expect(!strip.slots.contains { $0.restores })
        #expect(!strip.forget)
        #expect(strip.slots.map(\.layout) == PlacementStrip.standard)
        #expect(strip.slots[1].target == PlacementGeometry.target(for: .leftHalf, in: area))
    }

    // MARK: Restore

    @Test func aPlacedWindowTurnsItsSlotIntoRestore() {
        let placed = PlacedWindow(original: window, layout: .fill, requested: fill, placed: fill)
        let strip = plan(window: fill, memory: placed)
        #expect(!strip.forget)
        // Same place along the strip: lifting at once puts a filled window back.
        #expect(strip.slots[strip.start].restores)
        #expect(strip.slots[strip.start].layout == .fill)
        #expect(strip.slots[strip.start].target == window)
        #expect(strip.slots.filter(\.restores).count == 1)
    }

    @Test func theRestoreSlotIsTheLayoutThatPlacedIt() {
        let half = PlacementGeometry.target(for: .rightHalf, in: area)
        let strip = plan(window: half, memory: PlacedWindow(original: window, layout: .rightHalf, requested: half, placed: half))
        #expect(strip.slots.firstIndex { $0.restores } == 6)
        #expect(!strip.slots[3].restores)
        #expect(strip.slots[3].target == fill)
    }

    @Test func aWindowWithinTwoPointsOfWhereItWasPutStillRestores() {
        let placed = PlacedWindow(original: window, layout: .fill, requested: fill, placed: fill)
        #expect(plan(window: fill.offsetBy(dx: 2, dy: 0), memory: placed).slots[3].restores)
        #expect(plan(window: fill.insetBy(dx: 1, dy: 1), memory: placed).slots[3].restores)
    }

    @Test func aWindowTheAppKeptAtAnotherSizeStillRestores() {
        // The app took a slightly smaller size than asked and Edgewise centred it; either frame counts as placed.
        let kept = CGRect(x: 4, y: 3, width: 1432, height: 869)
        let placed = PlacedWindow(original: window, layout: .fill, requested: fill, placed: kept)
        #expect(plan(window: kept, memory: placed).slots[3].restores)
        #expect(plan(window: fill, memory: placed).slots[3].restores)
    }

    @Test func aWindowMovedOrResizedByHandIsForgotten() {
        let placed = PlacedWindow(original: window, layout: .fill, requested: fill, placed: fill)
        for moved in [fill.offsetBy(dx: 0, dy: -40), fill.insetBy(dx: 3, dy: 0), window] {
            let strip = plan(window: moved, memory: placed)
            #expect(strip.forget)
            #expect(!strip.slots.contains { $0.restores })
            #expect(strip.slots[3].target == fill)
        }
    }

    @Test func aFrameNowOnAnotherScreenIsForgotten() {
        // The window was on the left display before; it is on the primary one now. Restore never crosses screens.
        let before = CGRect(x: -1500, y: 100, width: 800, height: 600)
        let placed = PlacedWindow(original: before, layout: .fill, requested: fill, placed: fill)
        let strip = plan(window: fill, memory: placed, screens: [primary, left])
        #expect(strip.forget)
        #expect(!strip.slots.contains { $0.restores })
    }

    @Test func aLayoutTheStripDoesNotOfferKeepsItsMemory() {
        let corner = PlacementGeometry.target(for: .topLeft, in: area)
        let placed = PlacedWindow(original: window, layout: .topLeft, requested: corner, placed: corner)
        let strip = plan(window: corner, memory: placed)
        #expect(!strip.forget)
        #expect(!strip.slots.contains { $0.restores })
    }

    // MARK: What is remembered

    @Test func aPlacementRemembersTheFrameBefore() {
        let record = PlacementStrip.remembering(.fill, kept: nil, before: window, requested: fill, result: fill)
        #expect(record == PlacedWindow(original: window, layout: .fill, requested: fill, placed: fill))
    }

    @Test func aSecondPlacementKeepsTheFirstFrame() {
        let first = PlacedWindow(original: window, layout: .fill, requested: fill, placed: fill)
        let half = PlacementGeometry.target(for: .leftHalf, in: area)
        let second = PlacementStrip.remembering(.leftHalf, kept: first, before: fill, requested: half, result: half)
        #expect(second?.original == window)
        #expect(second?.layout == .leftHalf)
    }

    @Test func aPlacementThatChangesNothingRemembersNothing() {
        #expect(PlacementStrip.remembering(.fill, kept: nil, before: fill, requested: fill, result: fill) == nil)
        // Nor one that ends where the remembered frame was.
        let first = PlacedWindow(original: window, layout: .fill, requested: fill, placed: fill)
        #expect(PlacementStrip.remembering(.center, kept: first, before: fill, requested: window, result: window) == nil)
    }

    @Test func theMemoryKeepsTheMostRecentlyPlacedWindows() {
        var memory = PlacementMemory<Int>(capacity: 3)
        func record(_ x: CGFloat) -> PlacedWindow {
            PlacedWindow(original: CGRect(x: x, y: 0, width: 10, height: 10), layout: .fill, requested: fill, placed: fill)
        }
        for key in 1...3 { memory.remember(record(CGFloat(key)), for: key) }
        // Placing 1 again makes it the most recent; 4 then pushes out 2, the least recent.
        memory.remember(record(10), for: 1)
        memory.remember(record(4), for: 4)
        #expect(memory.count == 3)
        #expect(memory.recall(2) == nil)
        #expect(memory.recall(1) == record(10))
        #expect(memory.recall(3) == record(3))
        memory.forget(3)
        #expect(memory.recall(3) == nil)
        #expect(memory.count == 2)
        #expect(PlacementMemory<Int>().capacity == 32)
    }
}
