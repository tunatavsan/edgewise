import Foundation
import Testing

@testable import EdgewiseCore

private let width = CalibrationTestHand.width
private let height = CalibrationTestHand.height

/// A hand whose slides land `landing` millimetres from the edge, six on each side.
private func slidingHand(landing: [Double]) -> CalibrationTestHand {
    var hand = CalibrationTestHand()
    hand.step = "rightEdge"
    for millimetres in landing { hand.slide(.right, millimetresFromEdge: millimetres) }
    hand.step = "leftEdge"
    for millimetres in landing { hand.slide(.left, millimetresFromEdge: millimetres) }
    hand.quietEverydayUse()
    return hand
}

@Suite struct CalibrationAnalysisTests {
    @Test func aHandLandingOutsideTheDefaultBandGetsAWiderBandThatCatchesIt() throws {
        let hand = slidingHand(landing: [13, 13.4, 13.8, 14, 13.2, 13.6])
        let result = CalibrationAnalysis.analyze(hand.recording, current: Settings())
        let right = try #require(result.rows.first { $0.title == "Right edge slides" })
        #expect(right.before == 0)
        #expect(right.after == 6)
        #expect(right.total == 6)
        #expect(!right.isNegative)
        #expect(result.improves)
        let band = result.proposed.thresholds.band * width
        // The 95th percentile of the landings (14 mm) plus 1.5 mm.
        #expect(abs(band - 15.5) < 0.1)
        let change = try #require(result.changes.first { $0.name == "Edge band" })
        #expect(change.before == "12.5 mm")
        #expect(change.after == "15.5 mm")
        #expect(result.proposed.calibratedAt == nil)
    }

    @Test func aHandThatAlreadyWorksChangesNothingItCouldBreak() {
        let hand = slidingHand(landing: [3, 4, 5, 3.5, 4.5, 3])
        let result = CalibrationAnalysis.analyze(hand.recording, current: Settings())
        for row in result.rows {
            #expect(row.after >= row.before)
        }
        #expect(result.rows.allSatisfy { $0.before == $0.total })
    }

    @Test func aFalseTriggerInTheNegativeStepMakesTheSearchNarrowTheBand() throws {
        var hand = slidingHand(landing: [13, 13.4, 13.8, 14, 13.2, 13.6])
        // The pointer going straight up 15.2 mm from the right edge: inside the candidate band (15.5 mm), outside 15.
        hand.step = "pointer"
        for _ in 0..<4 { hand.slide(.right, millimetresFromEdge: 15.2) }
        let result = CalibrationAnalysis.analyze(hand.recording, current: Settings())
        let band = result.proposed.thresholds.band * width
        #expect(abs(band - 15.0) < 0.1)
        let pointer = try #require(result.rows.first { $0.title == "Mistakes during everyday use" })
        #expect(pointer.isNegative)
        #expect(pointer.before == 0)
        #expect(pointer.after == 0)
        #expect(pointer.total == 0)
        let right = try #require(result.rows.first { $0.title == "Right edge slides" })
        #expect(right.after == 6)
        #expect(result.improves)
    }

    @Test func aCandidateThatScoresLowerIsNeverProposed() {
        // One slide lands 23 mm in: the candidate band reaches it (+1 hit) but then the pointer's strokes 20 mm in
        // fire five times (-15), and no narrowing gets out of that before it loses the outlier again.
        var hand = CalibrationTestHand()
        hand.step = "rightEdge"
        for millimetres in [3.0, 3, 3, 3, 3, 23] { hand.slide(.right, millimetresFromEdge: millimetres) }
        hand.step = "leftEdge"
        for _ in 0..<6 { hand.slide(.left, millimetresFromEdge: 3) }
        hand.step = "pointer"
        for _ in 0..<5 { hand.slide(.right, millimetresFromEdge: 20) }
        let current = Settings()
        let result = CalibrationAnalysis.analyze(hand.recording, current: current)
        #expect(result.proposed == current)
        #expect(result.changes.isEmpty)
        #expect(!result.improves)
        let right = result.rows.first { $0.title == "Right edge slides" }
        #expect(right?.before == 5)
        #expect(right?.after == 5)
        let pointer = result.rows.first { $0.title == "Mistakes during everyday use" }
        #expect(pointer?.after == 0)
    }

    @Test func theScoreWeighsAMistakeThreeTimesAHit() {
        // Two slides land 23 mm in. The candidate band catches both (+2 hits) but then the pointer's one stroke 20 mm
        // in fires: +2 - 3 is a loss, +2 - 1 would not have been.
        var hand = CalibrationTestHand()
        hand.step = "rightEdge"
        for millimetres in [3.0, 3, 3, 3, 23, 23] { hand.slide(.right, millimetresFromEdge: millimetres) }
        hand.step = "pointer"
        hand.slide(.right, millimetresFromEdge: 20)
        let result = CalibrationAnalysis.analyze(hand.recording, current: Settings())
        #expect(result.proposed == Settings())
        #expect(!result.improves)
    }

    @Test func theDefaultsWinWhenTheCurrentSettingsAreWorseAndTheCandidateIsToo() {
        // Current settings with a band so narrow nothing lands in it; the slides land 4 mm in, the defaults catch them.
        // The candidate band (4 mm + 1.5) catches them too; either way the result catches all six and improves.
        var current = Settings()
        current.thresholds.band = 0.03
        var hand = CalibrationTestHand()
        hand.step = "rightEdge"
        for _ in 0..<6 { hand.slide(.right, millimetresFromEdge: 4.5) }
        hand.quietEverydayUse()
        let result = CalibrationAnalysis.analyze(hand.recording, current: current)
        #expect(result.improves)
        #expect(result.rows.first?.before == 0)
        #expect(result.rows.first?.after == 6)
    }

    @Test func aRecordingWithoutCalibrationStepsGivesNothing() {
        var hand = CalibrationTestHand()
        hand.step = "right-fast"
        hand.slide(.right, millimetresFromEdge: 4)
        let result = CalibrationAnalysis.analyze(hand.recording, current: Settings())
        #expect(result.rows.isEmpty)
        #expect(result.changes.isEmpty)
        #expect(!result.improves)
    }

    @Test func theAnalysisIsDeterministic() {
        let hand = slidingHand(landing: [13, 13.4, 13.8, 14, 13.2, 13.6])
        let a = CalibrationAnalysis.analyze(hand.recording, current: Settings())
        let b = CalibrationAnalysis.analyze(hand.recording, current: Settings())
        #expect(a == b)
    }

    @Test func percentilesAreNearestRank() {
        #expect(CalibrationAnalyzer.percentile([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 0.9) == 9)
        #expect(CalibrationAnalyzer.percentile([1, 2, 3, 4, 5, 6], 0.95) == 6)
        #expect(CalibrationAnalyzer.percentile([], 0.9) == nil)
    }

    // MARK: Other values

    @Test func tapsLandingHighGetATallerStrip() throws {
        var hand = CalibrationTestHand()
        hand.step = "bottomTaps"
        // Nine taps, 13 mm up: above the default 11.5 mm strip.
        for x in [0.1, 0.15, 0.2, 0.45, 0.5, 0.55, 0.8, 0.85, 0.9] { hand.tap(x: x, y: 13 / height) }
        hand.quietEverydayUse()
        let result = CalibrationAnalysis.analyze(hand.recording, current: Settings())
        let row = try #require(result.rows.first)
        #expect(row.title == "Bottom taps")
        #expect(row.before == 0)
        #expect(row.after == 9)
        #expect(abs(result.proposed.bottom.stripHeight * height - 14.5) < 0.1)
        #expect(result.changes.contains { $0.name == "Bottom strip height" })
    }

    @Test func aNarrowMiddleZoneIsFoundFromWhereTheTapsLanded() throws {
        var hand = CalibrationTestHand()
        hand.step = "bottomTaps"
        // This hand's middle taps spread wide: the outer ones land where the default zones say left and right.
        for x in [0.15, 0.18, 0.2] { hand.tap(x: x) }
        for x in [0.3, 0.5, 0.7] { hand.tap(x: x) }
        for x in [0.8, 0.82, 0.85] { hand.tap(x: x) }
        hand.quietEverydayUse()
        let result = CalibrationAnalysis.analyze(hand.recording, current: Settings())
        let row = try #require(result.rows.first)
        #expect(row.before == 7)
        #expect(row.after == 9)
        // The middle taps reach 0.2 from the centre, the side taps start 0.3 from it: the zone spans 0.5 of the width.
        #expect(abs(result.proposed.bottom.middleWidth - 0.5) < 0.001)
    }

    @Test func flicksStartingHighGetATallerZone() throws {
        var hand = CalibrationTestHand()
        hand.step = "bottomFlicks"
        let y = 14 / height
        for _ in 0..<3 { hand.flick(from: 0.3, to: 0.6, y: y) }
        for _ in 0..<3 { hand.flick(from: 0.6, to: 0.3, y: y) }
        hand.quietEverydayUse()
        let result = CalibrationAnalysis.analyze(hand.recording, current: Settings())
        let row = try #require(result.rows.first)
        #expect(row.title == "Bottom flicks")
        #expect(row.before == 0)
        #expect(row.after == 6)
        // Flicks start in the bottom strip: it grows to hold them.
        #expect(abs(result.proposed.bottom.stripHeight * height - 15.5) < 0.1)
    }

    @Test func scrubsLandingLowGetATallerTopBand() throws {
        var hand = CalibrationTestHand()
        hand.step = "topScrub"
        for _ in 0..<4 { hand.scrub(y: 1 - 16 / height) }
        hand.quietEverydayUse()
        let result = CalibrationAnalysis.analyze(hand.recording, current: Settings())
        let row = try #require(result.rows.first)
        #expect(row.title == "Top edge slides")
        #expect(row.before == 0)
        #expect(row.after == 4)
        #expect(abs(result.proposed.top.band * height - 17.5) < 0.1)
    }

    @Test func cornerTapsFartherInGetABiggerCorner() throws {
        var hand = CalibrationTestHand()
        hand.step = "cornerTaps"
        let x = 1 - 17 / width
        let y = 1 - 5 / height
        for _ in 0..<2 { hand.cornerTap(x: 0.5 - (0.5 - 17 / width), y: y); hand.cornerTap(x: 17 / width, y: y); hand.idle(1000) }
        for _ in 0..<2 { hand.cornerTap(x: x, y: y); hand.cornerTap(x: x, y: y); hand.idle(1000) }
        hand.quietEverydayUse()
        let result = CalibrationAnalysis.analyze(hand.recording, current: Settings())
        let row = try #require(result.rows.first)
        #expect(row.title == "Corner double taps")
        #expect(row.total == 4)
        #expect(row.before == 0)
        #expect(row.after == 4)
        #expect(abs(result.proposed.corners.sizeMillimetres - 18.5) < 0.1)
    }

    @Test func typingFalseTriggersRaiseTheQuietTimeAsFarAsTheHandAllows() throws {
        var hand = CalibrationTestHand()
        hand.step = "rightEdge"
        for _ in 0..<6 { hand.slide(.right, millimetresFromEdge: 4) }
        hand.step = "typing"
        // A slide that began 900 ms after a key press fires at the default 800 ms.
        for _ in 0..<3 { hand.touch(CalibrationTestHand.line(from: (0.97, 0.3), to: (0.97, 0.65), steps: 20), sinceKey: 900); hand.idle(300) }
        let current = Settings()
        let result = CalibrationAnalysis.analyze(hand.recording, current: current)
        let typing = try #require(result.rows.first { $0.title == "Mistakes while typing" })
        #expect(typing.before == 3)
        #expect(typing.after == 0)
        #expect(result.proposed.thresholds.keyQuietMilliseconds == 950)
        #expect(result.changes.contains { $0.name == "Quiet time after typing" && $0.after == "950 ms" })
        #expect(result.improves)
    }

    @Test func aMissingTypingStepLeavesTheQuietTimeAlone() {
        let hand = slidingHand(landing: [13, 13.4, 13.8, 14, 13.2, 13.6])
        let result = CalibrationAnalysis.analyze(hand.recording, current: Settings())
        #expect(result.proposed.thresholds.keyQuietMilliseconds == Settings().thresholds.keyQuietMilliseconds)
    }

    @Test func aSessionsOwnRecordingIsAnalysedLikeAnyOther() throws {
        var hand = CalibrationTestHand()
        for millimetres in [13, 13.4, 13.8, 14, 13.2, 13.6] { hand.slide(.right, millimetresFromEdge: millimetres) }
        // The session pauses before the next step; the hand waits it out.
        hand.idle(800)
        for millimetres in [13, 13.4, 13.8, 14, 13.2, 13.6] { hand.slide(.left, millimetresFromEdge: millimetres) }
        hand.idle(1000)
        hand.step = "pointer"
        var session = CalibrationSession(
            settings: Settings(), surface: .macBookPro14, steps: [.rightEdge, .leftEdge, .pointer])
        let attempts = hand.feed(&session)
        #expect(attempts.count == 12)
        #expect(attempts.allSatisfy { if case .missed = $0.outcome { true } else { false } })
        let result = CalibrationAnalysis.analyze(session.recording(), current: Settings())
        let right = try #require(result.rows.first { $0.title == "Right edge slides" })
        #expect(right.before == 0)
        #expect(right.after == 6)
        let left = try #require(result.rows.first { $0.title == "Left edge slides" })
        #expect(left.after == 6)
        #expect(result.improves)
    }
}
