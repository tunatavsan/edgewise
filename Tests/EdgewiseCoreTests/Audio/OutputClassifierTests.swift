import Testing

@testable import EdgewiseCore

@Suite struct OutputClassifierTests {
    typealias T = OutputClassifier.Transport

    @Test func fourCharacterCodesMatchCoreAudio() {
        #expect(T.builtIn == 0x626C_746E)
        #expect(T.bluetooth == 0x626C_7565)
        #expect(OutputClassifier.headphoneSource == 0x6864_706E)
    }

    @Test func theBuiltInOutputIsSpeakersUnlessTheJackHoldsHeadphones() {
        #expect(OutputClassifier.classify(transport: T.builtIn, dataSource: nil, name: "Laptop Speakers") == .speakers)
        #expect(OutputClassifier.classify(transport: T.builtIn, dataSource: 0x6973_706B, name: "Laptop Speakers") == .speakers)
        #expect(
            OutputClassifier.classify(transport: T.builtIn, dataSource: OutputClassifier.headphoneSource, name: "Headphones")
                == .headphones)
    }

    @Test func airPodsAreKnownByNameOrModel() {
        #expect(OutputClassifier.classify(transport: T.bluetooth, dataSource: nil, name: "Sam’s AirPods Pro") == .airPods)
        #expect(OutputClassifier.classify(transport: T.bluetooth, dataSource: nil, name: "Buds", modelUID: "Apple AirPods Max") == .airPods)
        #expect(OutputClassifier.classify(transport: T.bluetoothLE, dataSource: nil, name: "airpods") == .airPods)
    }

    @Test func otherBluetoothOutputsAreHeadphones() {
        #expect(OutputClassifier.classify(transport: T.bluetooth, dataSource: nil, name: "Studio Buds X") == .headphones)
        #expect(OutputClassifier.classify(transport: T.bluetoothLE, dataSource: nil, name: "Buds", modelUID: "ACME") == .headphones)
    }

    @Test func displayTransportsAreDisplays() {
        #expect(OutputClassifier.classify(transport: T.hdmi, dataSource: nil, name: "Monitor") == .display)
        #expect(OutputClassifier.classify(transport: T.displayPort, dataSource: nil, name: "Monitor") == .display)
    }

    @Test func everythingElseIsExternal() {
        for transport in [T.usb, T.airPlay, T.thunderbolt, T.aggregate, T.virtual, 0, nil] as [UInt32?] {
            #expect(OutputClassifier.classify(transport: transport, dataSource: nil, name: "Desk Speaker") == .external)
        }
    }

    @Test func aDeviceIsListedOnlyWithOutputStreamsVisibleAndAbleToBeTheDefault() {
        #expect(OutputClassifier.isListable(hasOutputStreams: true, hidden: false, canBeDefault: true))
        #expect(!OutputClassifier.isListable(hasOutputStreams: false, hidden: false, canBeDefault: true))
        #expect(!OutputClassifier.isListable(hasOutputStreams: true, hidden: true, canBeDefault: true))
        #expect(!OutputClassifier.isListable(hasOutputStreams: true, hidden: false, canBeDefault: false))
    }
}
