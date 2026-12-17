import Testing

@testable import EdgewiseCore

@Suite struct ScrubMathTests {
    @Test func aStripStartsOnItsStartIndex() {
        let position = ScrubMath.position(millimetres: 0, step: 12, count: 3, start: 1)
        #expect(position.index == 1)
        #expect(position.lead == 0)
    }

    @Test func aStepMovesOneItemEitherWayFromTheStart() {
        #expect(ScrubMath.position(millimetres: 12, step: 12, count: 3, start: 1).index == 2)
        #expect(ScrubMath.position(millimetres: -12, step: 12, count: 3, start: 1).index == 0)
    }

    @Test func aStripClampsAtBothEnds() {
        #expect(ScrubMath.position(millimetres: 200, step: 12, count: 3, start: 1).index == 2)
        #expect(ScrubMath.position(millimetres: -200, step: 12, count: 3, start: 1).index == 0)
        // A start beyond the list lands on its last item.
        #expect(ScrubMath.position(millimetres: 0, step: 12, count: 2, start: 5).index == 1)
    }

    @Test func theLeadIsTheShareTowardTheNextItem() {
        let position = ScrubMath.position(millimetres: 4.8, step: 12, count: 3, start: 1)
        #expect(position.index == 1)
        #expect(abs(position.lead - 0.4) < 1e-9)
        // The nearest item changes at half a step, and the lead flips sign with it.
        let past = ScrubMath.position(millimetres: 7.2, step: 12, count: 3, start: 1)
        #expect(past.index == 2)
        #expect(past.lead < 0)
    }

    @Test func theLeadStaysWithinOneAtAnEnd() {
        let position = ScrubMath.position(millimetres: 90, step: 12, count: 3, start: 1)
        #expect(position.index == 2)
        #expect(position.lead == 1)
    }

    @Test func withoutAStartItBehavesAsBefore() {
        #expect(ScrubMath.position(millimetres: 30, step: 12, count: 5).index == 3)
        #expect(ScrubMath.position(millimetres: -30, step: 12, count: 5).index == 0)
        #expect(ScrubMath.position(millimetres: -30, step: 12, count: nil).index == -3)
        #expect(ScrubMath.position(millimetres: 9999, step: 12, count: nil).index == ScrubMath.maxTabSteps)
    }
    // MARK: Window placement

    @Test func theDefaultStepReachesEveryPlacementSlotOnThePad() {
        let count = PlacementStrip.standard.count
        let start = ScrubMath.placementStart
        let step = TopSettings().stepMillimetres
        // The default is kept: four slots to the right lie at 42 mm, three to the left at 30 mm.
        #expect(ScrubMath.placementStep(step, count: count, start: start) == step)
        #expect(ScrubMath.placementPosition(millimetres: 42, step: step, count: count, start: start).index == count - 1)
        #expect(ScrubMath.placementPosition(millimetres: -30, step: step, count: count, start: start).index == 0)
        // Half the pad (about 62 mm) is well beyond either end.
        let halfPad = Surface.macBookPro14.widthMillimetres / 2
        #expect(ScrubMath.placementReachMillimetres < halfPad - 10)
    }

    @Test func aLongStepIsShortenedSoTheEndsStayReachable() {
        let count = PlacementStrip.standard.count
        let start = ScrubMath.placementStart
        for step in stride(from: TopSettings.stepRange.lowerBound, through: TopSettings.stepRange.upperBound, by: 1) {
            let reach = ScrubMath.placementReachMillimetres
            #expect(ScrubMath.placementPosition(millimetres: reach, step: step, count: count, start: start).index == count - 1)
            #expect(ScrubMath.placementPosition(millimetres: -reach, step: step, count: count, start: start).index == 0)
        }
        // Other strips keep the setting as it is.
        #expect(ScrubMath.position(millimetres: 45, step: 25, count: 8, start: 3).index == 5)
    }
}
