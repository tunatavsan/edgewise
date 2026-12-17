import Foundation
import Testing

@testable import EdgewiseCore

private let width = CalibrationTestHand.width
private let height = CalibrationTestHand.height

/// Slides landing 13 to 14 mm in on both sides, then a quiet everyday-use step: only the edge band needs to change.
private func outsideTheBand() -> CalibrationTestHand {
    var hand = CalibrationTestHand()
    hand.step = "rightEdge"
    for mm in [13, 13.4, 13.8, 14, 13.2, 13.6] { hand.slide(.right, millimetresFromEdge: mm) }
    hand.step = "leftEdge"
    for mm in [13, 13.4, 13.8, 14, 13.2, 13.6] { hand.slide(.left, millimetresFromEdge: mm) }
    return hand
}

@Suite struct CalibrationFixesTests {
    // MARK: Unrelated changes

    @Test func onlyTheValuesTheRecordingNeedsChange() {
        var hand = outsideTheBand()
        // Taps and flicks well inside the default strip, scrubs and corners well inside theirs: the candidate would
        // shrink all four, and nothing in the score would notice.
        hand.step = "bottomTaps"
        for x in [0.1, 0.15, 0.2, 0.45, 0.5, 0.55, 0.8, 0.85, 0.9] { hand.tap(x: x, y: 3 / height) }
        hand.step = "topScrub"
        for _ in 0..<4 { hand.scrub(y: 1 - 3 / height) }
        hand.quietEverydayUse()
        let current = Settings()
        let result = CalibrationAnalysis.analyze(hand.recording, current: current)
        #expect(result.improves)
        #expect(result.changes.map(\.name) == ["Edge band"])
        var expected = current
        expected.thresholds.band = result.proposed.thresholds.band
        #expect(result.proposed == expected)
    }

    // MARK: Plateau

    @Test(arguments: [3, 4]) func narrowingGoesOnThroughAPlateauToTheBandThatClearsTheMistakes(pointerHits: Int) throws {
        var hand = outsideTheBand()
        // The pointer runs up 14.6 mm in: the first candidate (15.5 mm) fires on it, 15.0 mm still does, 14.5 mm does not.
        hand.step = "pointer"
        for _ in 0..<pointerHits { hand.slide(.right, millimetresFromEdge: 14.6) }
        let result = CalibrationAnalysis.analyze(hand.recording, current: Settings())
        #expect(abs(result.proposed.thresholds.band * width - 14.5) < 0.1)
        let pointer = try #require(result.rows.first { $0.title == "Mistakes during everyday use" })
        #expect(pointer.after == 0)
        let right = try #require(result.rows.first { $0.title == "Right edge slides" })
        #expect(right.after == 6)
        #expect(result.improves)
    }

    // MARK: Untested widening

    @Test func withoutEverydayUseNothingIsWidened() {
        let hand = outsideTheBand()
        let result = CalibrationAnalysis.analyze(hand.recording, current: Settings())
        #expect(!result.everydayUseMeasured)
        #expect(result.proposed == Settings())
        #expect(result.changes.isEmpty)
        #expect(!result.improves)
    }

    @Test func typingAloneCountsAsEverydayUse() {
        var hand = outsideTheBand()
        hand.step = "typing"
        hand.idle(2000)
        let result = CalibrationAnalysis.analyze(hand.recording, current: Settings())
        #expect(result.everydayUseMeasured)
        #expect(result.proposed.thresholds.band > Settings().thresholds.band)
    }

    // MARK: Applying

    @Test func applyingTouchesOnlyWhatTheResultChanged() throws {
        let analysed = Settings()
        var proposed = analysed
        proposed.thresholds.band = 0.125
        proposed.bottom.stripHeight = 0.2
        let result = CalibrationResult(
            proposed: proposed, rows: [], changes: [], improves: true, baseline: analysed)
        // While the result was on screen: the top mode was changed, the power switch turned off, and the user
        // moved a value the result leaves alone.
        var now = analysed
        now.top.mode = .appSwitcher
        now.enabled = false
        now.corners.sizeMillimetres = 20
        now.thresholds.band = 0.05
        let date = Date(timeIntervalSince1970: 1_000_000)
        let merged = result.applying(to: now, at: date)
        #expect(merged.thresholds.band == 0.125)
        #expect(merged.bottom.stripHeight == 0.2)
        #expect(merged.top.mode == .appSwitcher)
        #expect(!merged.enabled)
        #expect(merged.corners.sizeMillimetres == 20)
        #expect(merged.calibratedAt == date)
    }

    // MARK: Redo

    @Test func aFingerHeldThroughARedoIsLeftOutOfTheAnalysisToo() throws {
        var hand = CalibrationTestHand()
        hand.step = "rightEdge"
        var session = CalibrationSession(settings: Settings(), surface: .macBookPro14, steps: [.rightEdge])
        // 30 mm in: in the outer third, where a slide counts as an attempt, but outside the band: it fires nothing.
        let x = 1 - CalibrationTestHand.wide(30)
        func held(_ y: Double, lifting: Bool = false) {
            hand.add([Contact(id: 9, x: x, y: y, size: 0.8, elongation: 1, lifting: lifting)])
        }
        for i in 0..<10 { held(0.3 + Double(i) * 0.01) }
        hand.feed(&session)
        session.redoStep()
        hand.frames = []
        // The finger stays on the pad through the redo and lifts later; then the six slides the step asks for.
        for i in 0..<10 { held(0.4 + Double(i) * 0.01) }
        held(0.5, lifting: true)
        hand.add([])
        for _ in 0..<6 { hand.slide(.right, millimetresFromEdge: 4) }
        let attempts = hand.feed(&session)
        #expect(attempts.count == 6)
        #expect(attempts.allSatisfy { $0.outcome == .hit })
        let recording = session.recording()
        #expect(recording.events.contains { $0.kind == Recording.redoKind && $0.contacts == [9] })
        let result = CalibrationAnalysis.analyze(recording, current: Settings())
        let row = try #require(result.rows.first)
        #expect(row.total == 6)
        #expect(row.before == 6)
    }

    // MARK: Recording

    @Test func theSessionsSettingsAndRedosSurviveTheFile() throws {
        var settings = Settings()
        settings.thresholds.band = 0.123
        settings.bindings = Bindings()
        var recording = Recording(
            devices: [RecordingDevice(family: 109, builtIn: true, widthMillimetres: width, heightMillimetres: height)],
            events: [RecordingEvent(kind: Recording.redoKind, step: "rightEdge", t: 5, contacts: [3, 9])])
        recording.calibrationSettings = settings
        let read = Recording(text: recording.serialized())
        #expect(read.calibrationSettings == settings)
        #expect(read.events == recording.events)
        #expect(read.isCalibration)
    }

    @Test func aSessionRecordsTheSettingsItRanUnder() {
        var settings = Settings()
        settings.thresholds.band = 0.123
        let session = CalibrationSession(settings: settings, surface: .macBookPro14, steps: [.rightEdge])
        #expect(session.recording().calibrationSettings?.thresholds.band == 0.123)
    }

    @Test func anOldRecordingWithoutTheLinesStillLoads() {
        let hand = outsideTheBand()
        let read = Recording(text: hand.recording.serialized())
        #expect(read.calibrationSettings == nil)
        #expect(read.events.isEmpty)
        #expect(read.isCalibration)  // its frames carry calibration step labels
        let v1 = Recording(text: "{\"step\":\"typing\",\"ts\":1.0,\"t\":1000,\"f\":1,\"dev\":109,\"btn\":0,\"c\":[]}\n")
        #expect(!v1.isCalibration)
    }
}
