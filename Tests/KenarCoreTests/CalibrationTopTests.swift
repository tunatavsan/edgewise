import Foundation
import Testing

@testable import KenarCore

private let surface = Surface.macBookPro14
private let width = surface.widthMillimetres
private let height = surface.heightMillimetres

/// One finger landing `landed` mm from the top, resting 240 ms (the hold that arms a seek), then going `sideways` mm
/// right and `down` mm down over 240 ms, then lifted.
private func stroke(landed: Double, sideways: Double, down: Double = 0, x: Double = 0.4, start: Double) -> [Frame] {
    var frames = (0..<30).map { index -> Frame in
        Frame(
            time: start + Double(index) * 8, contacts: [Contact(id: 1, x: x, y: 1 - landed / height, size: 0.6)],
            sinceKeyPress: 5000)
    }
    frames += (0...30).map { index -> Frame in
        let t = Double(index) / 30
        return Frame(
            time: start + 240 + Double(index) * 8,
            contacts: [Contact(id: 1, x: x + sideways * t / width, y: 1 - (landed + down * t) / height, size: 0.6)],
            sinceKeyPress: 5000)
    }
    frames.append(Frame(time: start + 488, contacts: []))
    return frames
}

private func recording(_ task: CalibrationTask, _ strokes: [(landed: Double, sideways: Double, down: Double)])
    -> CalibrationRecording
{
    CalibrationRecording(
        task: task,
        frames: strokes.enumerated().flatMap { index, s in
            stroke(landed: s.landed, sideways: s.sideways, down: s.down, start: Double(index) * 1000)
        })
}

@Suite struct CalibrationTopTests {
    @Test func theTopStripReachesWhereTheUsersSeeksLand() {
        // Seeks landing 17-18 mm down: just past the standard strip (17 mm).
        let seeks = recording(.seekTop, (0..<6).map { (17 + Double($0) * 0.2, 20, 0) })
        let result = CalibrationAnalysis.analyse([seeks], surface: surface)
        let band = result.thresholds.topBand * height
        #expect(band >= 19 && band <= 20, "band \(band)")
        #expect(result.seekScore?.slidesCaught == 6)
        #expect(result.seekScore?.falseStarts == 0)
        #expect(result.defaultSeekScore?.slidesCaught == 0)
        #expect(abs((result.topLanding ?? 0) - 18) < 0.3)
    }

    @Test func seeksLandingHighDoNotNarrowTheStrip() {
        // The author seeked higher up while calibrating than in use: the strip stays at the standard width.
        let seeks = recording(.seekTop, (0..<6).map { (3 + Double($0) * 0.3, 20, 0) })
        let result = CalibrationAnalysis.analyse([seeks], surface: surface)
        #expect(result.thresholds.topBand == GestureThresholds().topBand)
    }

    @Test func theStripNarrowsWhenAnotherTouchWouldSeek() {
        // Seeks land 8-12 mm down; a straight sideways touch in the tap step lands at 11.5 mm.
        let seeks = recording(.seekTop, [(8, 20, 0), (8.5, -20, 0), (9, 20, 0), (9.5, 20, 0), (10, 20, 0), (12, 20, 0)])
        let other = recording(.tap, [(11.5, 20, 0)])
        let result = CalibrationAnalysis.analyse([seeks, other], surface: surface)
        let band = result.thresholds.topBand * height
        #expect(band >= 10 && band < 11.5, "band \(band)")
        #expect(result.seekScore?.falseStarts == 0)
        #expect(result.seekScore?.slidesCaught == 5)
    }

    @Test func theStripNeverNarrowsBelowTheMinimum() {
        let seeks = recording(.seekTop, (0..<5).map { (4 + Double($0) * 0.5, 20, 0) })
        let other = recording(.tap, [(3, 20, 0)])
        let result = CalibrationAnalysis.analyse([seeks, other], surface: surface)
        #expect(result.thresholds.topBand >= GestureThresholds.minimumTopBand - 1e-9)
    }

    @Test func withoutTopStrokesTheStandardStripStays() {
        let result = CalibrationAnalysis.analyse([recording(.tap, [(30, 0, 0)])], surface: surface)
        #expect(result.thresholds.topBand == GestureThresholds().topBand)
        #expect(result.seekScore == nil)
    }

    @Test func aNarrowStoredStripGivesWayToTheDefault() {
        let settings = Settings.decode(Data(#"{"thresholds":{"topBand":0.066}}"#.utf8))
        #expect(settings.thresholds.topBand == GestureThresholds().topBand)
        var custom = Settings()
        custom.thresholds.topBand = 0.14
        #expect(Settings.decode(custom.encoded()).thresholds.topBand == 0.14)
    }
}
