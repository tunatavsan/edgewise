import Foundation
import Testing

@testable import KenarCore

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

@Suite struct BottomEdgeSettingsTests {
    @Test func olderSettingsSendToSpotifyWithTheCardOnDockGlass() {
        let old = #"{"swipe":{"enabled":true,"taps":true},"appearance":{"showHUD":true}}"#
        let settings = Settings.decode(Data(old.utf8))
        #expect(settings.swipe.spotifyDirect)
        #expect(settings.swipe.seek)
        #expect(settings.swipe.nextOnRight)
        #expect(settings.appearance.showSongCard)
        #expect(settings.appearance.glass == .dock)
    }

    @Test func turningSpotifyOffSurvivesARoundTrip() {
        var settings = Settings()
        settings.swipe.spotifyDirect = false
        settings.swipe.seek = false
        settings.appearance.showSongCard = false
        settings.appearance.glass = .lens
        let back = Settings.decode(settings.encoded())
        #expect(!back.swipe.spotifyDirect)
        #expect(!back.swipe.seek)
        #expect(!back.appearance.showSongCard)
        #expect(back.appearance.glass == .lens)
    }
}
