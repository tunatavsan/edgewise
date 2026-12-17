import Foundation
import Testing

@testable import EdgewiseCore

@Suite struct SettingsTests {
    @Test func roundTrips() {
        var settings = Settings()
        settings.edges.left = .volume
        settings.thresholds.band = 0.1
        settings.feedback.strength = .strong
        settings.calibratedAt = Date(timeIntervalSince1970: 1_000_000)
        #expect(Settings.decode(settings.encoded()) == settings)
    }

    @Test func missingKeysKeepEverythingElse() {
        let json = #"{"enabled":false,"edges":{"right":"brightness"},"feedback":{"strength":"light"}}"#
        let settings = Settings.decode(Data(json.utf8))
        #expect(settings.enabled == false)
        #expect(settings.edges.right == .brightness)
        #expect(settings.edges.left == .brightness)
        #expect(settings.feedback.strength == .light)
        #expect(settings.feedback.haptics == true)
        #expect(settings.thresholds == GestureThresholds())
    }

    @Test func outOfRangeValuesAreClamped() {
        let json = #"{"edges":{"sensitivity":-4},"thresholds":{"band":0.9},"minimumBrightness":7}"#
        let settings = Settings.decode(Data(json.utf8))
        #expect(settings.edges.sensitivity == 0.25)
        #expect(settings.thresholds.band == 0.2)
        #expect(settings.minimumBrightness == 0.5)
    }

    @Test func garbageGivesDefaults() {
        #expect(Settings.decode(Data("nope".utf8)) == Settings())
        #expect(Settings.decode(nil) == Settings())
    }
}

@Suite struct NewSettingsTests {
    @Test func olderSettingsGetTheBottomHUDAndMediaKeys() throws {
        let old = #"{"enabled":false,"appearance":{"showHUD":true,"hideDelay":2}}"#
        let settings = Settings.decode(Data(old.utf8))
        #expect(settings.enabled == false)
        #expect(settings.appearance.hideDelay == 2)
        #expect(settings.appearance.position == .bottom)
        #expect(settings.keys.handleMediaKeys)
        #expect(settings.keys.stepPercent == 5)
    }

    @Test func keyStepIsClamped() throws {
        let settings = Settings.decode(Data(#"{"keys":{"stepPercent":90}}"#.utf8))
        #expect(settings.keys.stepPercent == 25)
    }
}

@Suite struct FeelSettingsTests {
    @Test func feelSettingsDecodeTolerantly() throws {
        let settings = Settings.decode(Data(#"{"feel":{"headphoneLimit":150,"boostDetents":[900,2000,900],"magnets":false}}"#.utf8))
        #expect(settings.feel.headphoneLimit == 100)
        #expect(settings.feel.boostDetents == [900])
        #expect(!settings.feel.magnets)
        #expect(settings.feel.brightnessDetents == [100, 200, 300, 400])
        #expect(Settings.decode(Data("{}".utf8)).feel == FeelSettings())
        #expect(Settings.decode(Data(#"{"feel":{"headphoneLimit":72}}"#.utf8)).feel.headphoneLimit == 70)
    }
}

@Suite struct SettingsVersion2Tests {
    @Test func version1SettingsCarryOverWithTheBottomStripAndItsBindings() {
        let old = #"""
            {"thresholds":{"keyQuietMilliseconds":778,"topBand":0.13,"maxContactSize":1.43},
             "swipe":{"enabled":true,"taps":false,"nextOnRight":false,"flickZone":0.13,"seek":true},
             "appearance":{"glass":"lens"},"edges":{"left":"brightness","right":"volume"}}
            """#
        let settings = Settings.load(current: nil, legacy: Data(old.utf8))
        #expect(settings.thresholds.keyQuietMilliseconds == 778)
        #expect(settings.thresholds.maxContactSize == 1.43)
        #expect(settings.appearance.glass == .lens)
        #expect(!settings.bottom.taps)
        #expect(settings.bottom.flicks)
        #expect(settings.bottom.flickZone == 0.13)
        #expect(settings.bindings[.bottomFlickLeft] == .nextTrack)
        #expect(settings.bindings[.bottomFlickRight] == .previousTrack)
        #expect(settings.bindings[.bottomMiddleTap] == .playPause)
        #expect(settings.top == TopSettings())
    }

    @Test func storedVersion2SettingsWinOverVersion1() {
        var stored = Settings()
        stored.media.skipSeconds = 15
        let settings = Settings.load(current: stored.encoded(), legacy: Data(#"{"enabled":false}"#.utf8))
        #expect(settings.media.skipSeconds == 15)
        #expect(settings.enabled)
    }

    @Test func defaultsSplitTheBottomStripIntoBackPlayAndForward() {
        let settings = Settings()
        #expect(settings.bindings[.bottomLeftTap] == .skipBackward)
        #expect(settings.bindings[.bottomMiddleTap] == .playPause)
        #expect(settings.bindings[.bottomRightTap] == .skipForward)
        #expect(settings.bindings[.bottomFlickLeft] == .previousTrack)
        #expect(settings.bindings[.bottomFlickRight] == .nextTrack)
        #expect(settings.bindings[.topLeftDoubleTap] == .missionControl)
        #expect(settings.bindings[.topRightDoubleTap] == .muteToggle)
        #expect(settings.bottom.zone(atX: 0.1) == .left)
        #expect(settings.bottom.zone(atX: 0.5) == .middle)
        #expect(settings.bottom.zone(atX: 0.9) == .right)
        #expect(settings.media.skipSeconds == 10)
        #expect(settings.top.mode == .appSwitcher)
    }

    @Test func bindingsRoundTripAndForgetUnknownOrBrokenEntries() throws {
        var settings = Settings()
        settings.bindings[.topLeftDoubleTap] = .openApp(bundleID: "com.example.app")
        settings.bindings[.bottomMiddleTap] = .keyboardShortcut(KeyCombo(keyCode: 48, modifiers: 0x40000, display: "⌃⇥"))
        let back = Settings.decode(settings.encoded())
        #expect(back.bindings == settings.bindings)
        let odd = #"{"bindings":{"bottomLeftTap":{"nextTrack":{}},"nope":{"none":{}},"bottomRightTap":{"teleport":{}}}}"#
        let read = Settings.decode(Data(odd.utf8))
        #expect(read.bindings[.bottomLeftTap] == .nextTrack)
        #expect(read.bindings[.bottomRightTap] == .skipForward)
    }

    @Test func outOfRangeSectionsAreClamped() {
        let json = #"{"bottom":{"stripHeight":5,"middleWidth":0},"top":{"band":-1,"mode":"warp"},"media":{"skipSeconds":900}}"#
        let settings = Settings.decode(Data(json.utf8))
        #expect(settings.bottom.stripHeight == BottomSettings.stripHeightRange.upperBound)
        #expect(settings.bottom.middleWidth == BottomSettings.middleWidthRange.lowerBound)
        #expect(settings.top.band == TopSettings.bandRange.lowerBound)
        #expect(settings.top.mode == .appSwitcher)
        #expect(settings.media.skipSeconds == 60)
    }
}
