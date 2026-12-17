import Testing

@testable import EdgewiseCore

@Suite struct BrightnessFlickTests {
    private func next(_ start: Double, _ direction: Double, peak: Double? = 1600) -> Double? {
        BrightnessFlick.next(from: start, towards: direction, floor: 20, top: 600, peak: peak)
    }

    @Test func upThroughTheNormalRangeAndIntoTheBoost() {
        #expect(next(20, 1) == 200)
        #expect(next(150, 1) == 200)
        #expect(next(200, 1) == 400)
        #expect(next(400, 1) == 600)
        #expect(next(600, 1) == 800)
        #expect(next(800, 1) == 1000)
        #expect(next(1400, 1) == 1600)
        #expect(next(1600, 1) == nil)
    }

    @Test func downThroughTheBoostAndTheNormalRange() {
        #expect(next(1600, -1) == 1400)
        #expect(next(800, -1) == 600)
        #expect(next(600, -1) == 400)
        #expect(next(400, -1) == 200)
        #expect(next(200, -1) == 20)
        #expect(next(20, -1) == nil)
    }

    @Test func aFlickUpFromJustBelowTheTopStopsAtTheTop() {
        #expect(next(583, 1) == 600)
        #expect(next(590, 1) == 600)
    }

    @Test func aStartCloseToAStopCountsAsOnIt() {
        #expect(next(596, 1) == 800)
        #expect(next(404, -1) == 200)
        #expect(next(795, 1) == 1000)
    }

    @Test func withoutTheBoostTheTopIsTheLastStop() {
        #expect(next(600, 1, peak: nil) == nil)
        #expect(next(450, 1, peak: nil) == 600)
    }

    @Test func aDimmerPanelKeepsItsOwnTop() {
        #expect(BrightnessFlick.next(from: 400, towards: 1, floor: 10, top: 500, peak: 1000) == 500)
        #expect(BrightnessFlick.next(from: 500, towards: 1, floor: 10, top: 500, peak: 1000) == 800)
        #expect(BrightnessFlick.next(from: 800, towards: 1, floor: 10, top: 500, peak: 1000) == 1000)
    }
}
