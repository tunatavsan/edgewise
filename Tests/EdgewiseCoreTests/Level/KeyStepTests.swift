import Testing

@testable import EdgewiseCore

@Suite struct HeadphoneLimitTests {
    @Test func appliesOnlyToHeadphonesWithALimitBelowFull() {
        #expect(HeadphoneLimit.cap(headphones: true, limitPercent: 70) == 0.7)
        #expect(HeadphoneLimit.cap(headphones: false, limitPercent: 70) == nil)
        #expect(HeadphoneLimit.cap(headphones: true, limitPercent: 0) == nil)
        #expect(HeadphoneLimit.cap(headphones: true, limitPercent: 100) == nil)
    }

    @Test func aPressStopsAtTheCapFromBelowButGoesOnFromIt() {
        #expect(HeadphoneLimit.clamp(level: 0.65, next: 0.75, cap: 0.7) == 0.7)
        #expect(HeadphoneLimit.clamp(level: 0.7, next: 0.75, cap: 0.7) == 0.75)
        #expect(HeadphoneLimit.clamp(level: 0.699, next: 0.75, cap: 0.7) == 0.75)
        #expect(HeadphoneLimit.clamp(level: 0.5, next: 0.55, cap: 0.7) == 0.55)
        #expect(HeadphoneLimit.clamp(level: 0.65, next: 0.75, cap: nil) == 0.75)
    }

    @Test func theHUDMarksTheCapWhileAtOrBelowIt() {
        #expect(HeadphoneLimit.shown(level: 0.7, cap: 0.7) == 0.7)
        #expect(HeadphoneLimit.shown(level: 0.7005, cap: 0.7) == 0.7)
        #expect(HeadphoneLimit.shown(level: 0.75, cap: 0.7) == nil)
    }
}

@Suite struct KeyStepTests {
    @Test func stepsLandOnTheLattice() {
        #expect(abs(KeyStep.stepped(0.52, by: 0.05, up: true) - 0.55) < 1e-9)
        #expect(abs(KeyStep.stepped(0.52, by: 0.05, up: false) - 0.5) < 1e-9)
        #expect(abs(KeyStep.stepped(0.5, by: 0.05, up: true) - 0.55) < 1e-9)
        #expect(abs(KeyStep.stepped(0.5, by: 0.05, up: false) - 0.45) < 1e-9)
        #expect(KeyStep.stepped(0.98, by: 0.05, up: true) == 1)
        #expect(KeyStep.stepped(0.02, by: 0.05, up: false) == 0)
    }

    @Test func aFineStepIsAFifth() {
        #expect(KeyStep.size(percent: 5, fine: false) == 0.05)
        #expect(abs(KeyStep.size(percent: 5, fine: true) - 0.01) < 1e-12)
        #expect(KeyStep.size(percent: 10, fine: false) == 0.1)
    }

    @Test func theFirstPressUpAfterAMuteOnlyUnmutes() {
        let result = KeyStep.volume(level: 0.4, muted: true, up: true, step: 0.05, cap: nil)
        #expect(result == KeyStep.Volume(level: 0.4, muted: false))
        let silent = KeyStep.volume(level: 0, muted: true, up: true, step: 0.05, cap: nil)
        #expect(abs(silent.level - 0.05) < 1e-9 && !silent.muted)
    }

    @Test func pressingDownToZeroMutes() {
        let result = KeyStep.volume(level: 0.05, muted: false, up: false, step: 0.05, cap: nil)
        #expect(result.level == 0 && result.muted)
        let still = KeyStep.volume(level: 0.5, muted: false, up: false, step: 0.05, cap: nil)
        #expect(!still.muted)
    }

    @Test func aPressUpStopsAtTheHeadphoneCap() {
        let result = KeyStep.volume(level: 0.68, muted: false, up: true, step: 0.05, cap: 0.7)
        #expect(result.level == 0.7)
        #expect(KeyStep.volume(level: 0.7, muted: false, up: true, step: 0.05, cap: 0.7).level > 0.7)
    }

    @Test func brightnessNeverGoesBelowTheMinimum() {
        #expect(KeyStep.brightness(level: 0.04, up: false, step: 0.05, minimum: 0.02) == 0.02)
        // Already below the minimum: the level itself is the floor, so a press up is not pulled down.
        #expect(KeyStep.brightness(level: 0.01, up: true, step: 0.05, minimum: 0.02) == 0.05)
        #expect(abs(KeyStep.brightness(level: 0.5, up: true, step: 0.05, minimum: 0.02) - 0.55) < 1e-9)
    }

    @Test func aSecondPressAtTheTopWithin400MillisecondsGoesThrough() {
        #expect(KeyStep.isDoublePress(last: 1000, now: 1399))
        #expect(!KeyStep.isDoublePress(last: 1000, now: 1400))
        #expect(!KeyStep.isDoublePress(last: nil, now: 1000))
    }
}
