import Foundation
import Testing

@testable import EdgewiseCore

private func sample() -> Recording {
    let device = RecordingDevice(family: 109, builtIn: true, widthMillimetres: 124.8, heightMillimetres: 76.8, t: 1)
    let other = RecordingDevice(family: 129, builtIn: false, widthMillimetres: 156, heightMillimetres: 110.4, t: 2)
    let frames = [
        RecordedFrame(
            step: "tap", t: 10, number: 1,
            frame: Frame(
                time: 5000.5, contacts: [Contact(id: 3, x: 0.25, y: 0.5, size: 0.75, fingerID: 2, elongation: 1.5)],
                buttonDown: false, sinceKeyPress: 1234)),
        RecordedFrame(
            step: "tap", t: 18, number: 2,
            frame: Frame(
                time: 5008.5,
                contacts: [Contact(id: 3, x: 0.25, y: 0.5, size: 0.75, fingerID: 2, elongation: 1.5, lifting: true)],
                buttonDown: true)),
        RecordedFrame(step: "tap", t: 26, number: 3, frame: Frame(time: 5016.5, contacts: [])),
        RecordedFrame(
            step: "click#2", t: 40, number: 4,
            frame: Frame(time: 5030, contacts: [Contact(id: 4, x: 0.75, y: 0.125, size: 0.5)], sinceKeyPress: 90)),
    ]
    let events = [
        RecordingEvent(kind: "step", step: "tap", t: 5), RecordingEvent(kind: "step", step: "click#2", t: 35),
    ]
    return Recording(devices: [device, other], events: events, frames: frames)
}

@Suite struct RecordingTests {
    @Test func aRecordingSurvivesAWriteAndRead() {
        let original = sample()
        let copy = Recording(text: original.serialized())
        #expect(copy.skippedLines == 0)
        #expect(copy.devices == original.devices)
        #expect(copy.events == original.events)
        #expect(copy.frames == original.frames)
    }

    @Test func writingTwiceGivesTheSameText() {
        let text = sample().serialized()
        #expect(Recording(text: text).serialized() == text)
    }

    @Test func aWrittenFrameCarriesTheV1Fields() throws {
        let line = try #require(sample().serialized().split(separator: "\n").first { $0.contains("\"f\":1,") })
        let object = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        #expect(object["step"] as? String == "tap")
        #expect(object["dev"] as? Int == 109)
        #expect(object["btn"] as? Int == 0)
        #expect(object["key"] as? Double == 1234)
        #expect(object["ts"] as? Double == 5.0005)
        #expect((object["hex"] as? String)?.count == 192)
        #expect((object["c"] as? [[Double]])?.first?.count == 15)
    }

    @Test func aFrameWithoutAKeyPressHasNoKeyField() {
        let text = sample().serialized()
        let third = text.split(separator: "\n").first { $0.contains("\"f\":3,") }
        #expect(third?.contains("\"key\"") == false)
        #expect(Recording(text: text).frames[2].frame.sinceKeyPress == .infinity)
    }

    @Test func stepsSplitWhereTheLabelChangesAndNamesDropTheRepeatSuffix() {
        let steps = sample().steps()
        #expect(steps.map(\.label) == ["tap", "click#2"])
        #expect(steps.map(\.name) == ["tap", "click"])
        #expect(steps[0].frames.count == 3)
    }

    @Test func thePrimaryDeviceIsTheBuiltInOne() {
        let recording = sample()
        #expect(recording.primaryDevice?.family == 109)
        #expect(recording.primaryDevice?.surface == Surface(widthMillimetres: 124.8, heightMillimetres: 76.8))
        var other = recording
        other.frames.append(RecordedFrame(family: 129, step: "tap", frame: Frame(time: 1, contacts: [])))
        #expect(other.steps().flatMap(\.frames).allSatisfy { $0.family == 109 })
        #expect(other.steps(family: 129).count == 1)
    }

    @Test func theOldNumberRowsAreRead() {
        let text = """
            {"step":"left","ts":100.25,"t":4,"f":7,"dev":109,"n":2,"btn":1,"key":55,"c":[[2,4,0.1,0.2,0,0,0.5,8,4,0,0,0,2,1,7],[3,5,0.9,0.8,0,0,0.6,5,5,0,0,0,0,1,7],[4,1,0.5,0.5,0,0,0.5,5,5],[1,2]]}
            """
        let recording = Recording(text: text)
        #expect(recording.skippedLines == 0)
        let frame = recording.frames[0].frame
        #expect(frame.time == 100_250)
        #expect(frame.buttonDown)
        #expect(frame.sinceKeyPress == 55)
        // The hovering contact and the malformed row are not on the glass.
        #expect(frame.contacts.map(\.id) == [2, 3])
        #expect(frame.contacts[0].elongation == 2)
        #expect(frame.contacts[0].fingerID == 2)
        #expect(!frame.contacts[0].lifting && frame.contacts[1].lifting)
    }

    @Test func badLinesAreCountedNotTrusted() {
        let recording = Recording(text: "not json\n{\"step\":\"x\"}\n{\"event\":\"step\",\"step\":\"x\",\"t\":1}\n")
        #expect(recording.skippedLines == 2)
        #expect(recording.events.count == 1)
        #expect(recording.frames.isEmpty)
    }

    @Test func aRecordingReplaysThroughThePipelineLikeTheFramesItHolds() {
        // A tap in the middle of the bottom strip, written and read back, still taps.
        var frames: [RecordedFrame] = []
        for index in 0..<8 {
            frames.append(
                RecordedFrame(
                    step: "tap", t: Double(index) * 8, number: index,
                    frame: Frame(time: 1000 + Double(index) * 8, contacts: [Contact(id: 1, x: 0.5, y: 0.05, size: 0.8)])))
        }
        frames.append(
            RecordedFrame(
                step: "tap", t: 64, number: 8,
                frame: Frame(time: 1064, contacts: [Contact(id: 1, x: 0.5, y: 0.05, size: 0.8, lifting: true)])))
        let copy = Recording(text: Recording(devices: [], events: [], frames: frames).serialized())
        var pipeline = GesturePipeline(configuration: GestureConfiguration(), surface: .macBookPro14)
        let events = copy.frames.flatMap { pipeline.feed($0.frame) }
        #expect(events == [.bottomTap(.middle)])
    }

    @Test func aFileOnDiskRoundTrips() throws {
        let path = NSTemporaryDirectory() + "edgewise-recording-\(UUID().uuidString).jsonl"
        defer { try? FileManager.default.removeItem(atPath: path) }
        try sample().write(to: path)
        #expect(try Recording.read(contentsOf: path).frames == sample().frames)
        #expect(throws: Recording.ReadError.self) { try Recording.read(contentsOf: path + ".missing") }
    }
}
