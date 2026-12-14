import Foundation
import Testing

@testable import KenarCore

private let surface = Surface.macBookPro14
private let height = surface.heightMillimetres
private let width = surface.widthMillimetres

/// One quick sideways flick landing `landed` mm above the bottom, 15 mm in 96 ms, then a lift.
private func flick(landed: Double, start: Double, rightwards: Bool) -> [Frame] {
    let y = landed / height
    let x0 = 0.4
    let travel = (rightwards ? 15 : -15) / width
    var frames = (0...12).map { step in
        Frame(
            time: start + Double(step) * 8,
            contacts: [Contact(id: Int(start) + 1, x: x0 + travel * Double(step) / 12, y: y, size: 0.8)])
    }
    frames.append(Frame(time: start + 13 * 8, contacts: []))
    return frames
}

@Suite struct CalibrationBottomTests {
    @Test func theFlickZoneReachesWhereTheUsersFlicksLand() {
        let frames = (0..<8).flatMap { flick(landed: 24 + Double($0) * 0.15, start: Double($0) * 1000, rightwards: $0 % 2 == 0) }
        let result = CalibrationAnalysis.analyse([CalibrationRecording(task: .flickBottom, frames: frames)], surface: surface)
        let zone = (result.flickZone ?? 0) * height
        #expect(zone >= 25.5 && zone <= 27, "zone \(zone)")
        #expect(result.flickScore?.slidesCaught == 8)
        #expect(result.flickScore?.falseStarts == 0)
        // The standard 22 mm zone misses every one of them.
        #expect(result.defaultFlickScore?.slidesCaught == 0)
        #expect(abs((result.bottomLanding ?? 0) - 25) < 0.3)
    }

    @Test func noFlicksLeaveTheZoneAlone() {
        let result = CalibrationAnalysis.analyse([], surface: surface)
        #expect(result.flickZone == nil)
        #expect(result.flickScore == nil)
    }
}
