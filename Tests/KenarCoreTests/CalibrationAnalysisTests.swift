import Foundation
import Testing

@testable import KenarCore

private func touch(x: Double, from y0: Double, to y1: Double, start: Double, size: Double, button: Bool = false)
    -> [Frame]
{
    var frames = (0...20).map { index in
        Frame(
            time: start + Double(index) * 8,
            contacts: [Contact(id: Int(start), x: x, y: y0 + (y1 - y0) * Double(index) / 20, size: size)],
            buttonDown: button, sinceKeyPress: 5000)
    }
    frames.append(Frame(time: start + 170, contacts: []))
    return frames
}

@Suite struct CalibrationAnalysisTests {
    @Test func splitsFramesIntoTouches() {
        let frames = touch(x: 0.97, from: 0.2, to: 0.8, start: 0, size: 0.7)
            + touch(x: 0.02, from: 0.8, to: 0.2, start: 1000, size: 0.7)
        #expect(CalibrationAnalysis.touches(in: frames).count == 2)
    }

    @Test func scoresSlidesAndFalseStarts() {
        let slides = CalibrationRecording(
            task: .slideRight,
            frames: (0..<5).flatMap { touch(x: 0.97, from: 0.2, to: 0.8, start: Double($0) * 1000, size: 0.7) })
        let clicks = CalibrationRecording(
            task: .click,
            frames: (0..<4).flatMap {
                touch(x: 0.97, from: 0.5, to: 0.52, start: 9000 + Double($0) * 1000, size: 0.8, button: true)
            })
        let score = CalibrationAnalysis.score([slides, clicks], thresholds: GestureThresholds(), surface: .macBookPro14)
        #expect(score == CalibrationScore(slidesCaught: 5, slides: 5, falseStarts: 0, others: 4))
    }

    @Test func bigFingersRaiseTheSizeLimitBelowThePalm() {
        let slides = CalibrationRecording(
            task: .slideLeft,
            frames: (0..<5).flatMap { touch(x: 0.02, from: 0.2, to: 0.8, start: Double($0) * 1000, size: 1.25) })
        let typing = CalibrationRecording(
            task: .typing,
            frames: (0..<5).flatMap { touch(x: 0.3, from: 0.2, to: 0.25, start: 9000 + Double($0) * 1000, size: 3) },
            keyPresses: stride(from: 0.0, to: 20_000, by: 400).map { $0 })
        let result = CalibrationAnalysis.analyse([slides, typing], surface: .macBookPro14)
        #expect(result.thresholds.maxContactSize > 1.25)
        #expect(result.thresholds.maxContactSize < 3)
        #expect(result.score.slidesCaught == 5)
        #expect(result.thresholds.keyQuietMilliseconds == 520)
    }
}
