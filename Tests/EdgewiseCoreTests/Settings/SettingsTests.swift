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
        // Edgewise 1's flick zone has no counterpart: flicks start in the strip, whose height is the default.
        #expect(settings.bottom.stripHeight == BottomSettings().stripHeight)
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
        #expect(settings.top.mode == .windowPlacement)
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

    @Test func everyTopModeSurvivesStorage() {
        for mode in TopMode.allCases {
            var settings = Settings()
            settings.top.mode = mode
            #expect(Settings.decode(settings.encoded()).top.mode == mode)
        }
    }

    @Test func aSavedAppSwitcherStaysAnAppSwitcher() {
        let saved = Settings.decode(Data(#"{"top":{"mode":"appSwitcher"}}"#.utf8))
        #expect(saved.top.mode == .appSwitcher)
    }

    @Test func outOfRangeSectionsAreClamped() {
        let json = #"{"bottom":{"stripHeight":5,"middleWidth":0},"top":{"band":-1,"mode":"warp"},"media":{"skipSeconds":900}}"#
        let settings = Settings.decode(Data(json.utf8))
        #expect(settings.bottom.stripHeight == BottomSettings.stripHeightRange.upperBound)
        #expect(settings.bottom.middleWidth == BottomSettings.middleWidthRange.lowerBound)
        #expect(settings.top.band == TopSettings.bandRange.lowerBound)
        #expect(settings.top.mode == .windowPlacement)
        #expect(settings.media.skipSeconds == 60)
    }
}

@Suite struct ThresholdStorageTests {
    @Test func everyThresholdFieldSurvivesStorage() throws {
        var t = GestureThresholds()
        t.band = 0.12
        t.activationMillimetres = 2
        t.activationWindowMilliseconds = 700
        t.maxDriftMillimetres = 2.5
        t.maxContactSize = 1.3
        t.keyQuietMilliseconds = 900
        t.earlyCancelMilliseconds = 160
        t.edgeTypingBand = 0.02
        t.edgeTypingMilliseconds = 1300
        t.peekQuietMilliseconds = 2100
        t.peekMaxSize = 1.1
        t.peekMaxDriftMillimetres = 1.2
        t.restingLeadMilliseconds = 350
        t.restingMoveMillimetres = 1.1
        t.palmGrowthSize = 1.4
        t.palmGrowthMilliseconds = 260
        t.palmElongation = 1.7
        t.palmActivationMillimetres = 9
        t.maxSlope = 0.9
        t.slopeFloorMillimetres = 0.7
        t.innerInsetMillimetres = 6
        t.innerActivationMillimetres = 2.7
        t.innerMaxSlope = 0.55
        t.deepInsetMillimetres = 11
        t.deepActivationMillimetres = 4.5
        t.deepMaxSlope = 0.25
        t.sidewaysEndMillimetres = 9
        t.sidewaysTravelShare = 0.4
        t.sidewaysHardMillimetres = 22
        t.sidewaysUndoMilliseconds = 550
        var settings = Settings()
        settings.thresholds = t
        #expect(Settings.decode(settings.encoded()).thresholds == t)
        // Every stored field is written: a field added later without a coding key fails here.
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(t)) as? [String: Any]
        #expect(json?.count == Mirror(reflecting: t).children.count)
    }

    @Test func aDamagedVersion2BlobNeverFallsBackToVersion1() {
        let old = Data(#"{"enabled":false,"thresholds":{"band":0.15}}"#.utf8)
        // Not JSON at all: nothing to read, so the defaults, not the old settings.
        #expect(Settings.load(current: Data("garbage".utf8), legacy: old) == Settings())
        // Readable parts win field by field; the damaged part is default; v1 stays out of it.
        let partly = Data(#"{"thresholds":{"band":0.16},"bottom":"damaged","keys":{"stepPercent":10}}"#.utf8)
        let loaded = Settings.load(current: partly, legacy: old)
        #expect(loaded.thresholds.band == 0.16)
        #expect(loaded.keys.stepPercent == 10)
        #expect(loaded.bottom == BottomSettings())
        #expect(loaded.enabled)
        // Version 1 is read only when there is no version 2 blob at all.
        #expect(!Settings.load(current: nil, legacy: old).enabled)
    }
}

@Suite struct AnimateWindowsSettingTests {
    @Test func windowsGlideByDefault() {
        #expect(TopSettings().animateWindows)
    }

    @Test func settingsSavedBeforeTheKeyStillGlide() {
        let old = #"{"top":{"mode":"windowPlacement","band":0.2}}"#
        let settings = Settings.decode(Data(old.utf8))
        #expect(settings.top.animateWindows)
        #expect(settings.top.band == 0.2)
    }

    @Test func turningItOffIsKept() {
        var settings = Settings()
        settings.top.animateWindows = false
        #expect(Settings.decode(settings.encoded()).top.animateWindows == false)
    }
}
