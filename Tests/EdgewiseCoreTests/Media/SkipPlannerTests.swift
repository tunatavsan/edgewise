import Foundation
import Testing

@testable import EdgewiseCore

@Suite struct SkipPlannerTests {
    let now = Date(timeIntervalSince1970: 1_000_000)

    func item(elapsed: Double? = 100, duration: Double? = 240, rate: Double = 0, ad: Bool = false, stamp: Date? = nil)
        -> NowPlaying
    {
        NowPlaying(
            bundleID: "com.example.player", title: "Sample", artist: "Artist", duration: duration, elapsed: elapsed,
            timestamp: stamp ?? now, rate: rate, isAdvertisement: ad)
    }

    @Test func forwardFromPausedPosition() {
        let plan = SkipPlanner.plan(seconds: 10, nowPlaying: item(), pending: nil, at: now)
        #expect(plan == .seek(to: 110))
    }

    @Test func backwardFromPlayingPositionRunsOn() {
        // 100 s at the stamp, playing for 4 s since: now at 104, back 10 is 94.
        let playing = item(rate: 1, stamp: now.addingTimeInterval(-4))
        #expect(SkipPlanner.plan(seconds: -10, nowPlaying: playing, pending: nil, at: now) == .seek(to: 94))
    }

    @Test func clampsAtTheStart() {
        let plan = SkipPlanner.plan(seconds: -10, nowPlaying: item(elapsed: 3), pending: nil, at: now)
        #expect(plan == .seek(to: 0))
    }

    @Test func clampsOneSecondBeforeTheEnd() {
        let plan = SkipPlanner.plan(seconds: 10, nowPlaying: item(elapsed: 235), pending: nil, at: now)
        #expect(plan == .seek(to: 239))
    }

    @Test func veryShortItemClampsToZero() {
        let plan = SkipPlanner.plan(seconds: 10, nowPlaying: item(elapsed: 0.2, duration: 0.8), pending: nil, at: now)
        #expect(plan == .seek(to: 0))
    }

    @Test func chainedSkipsBuildOnThePendingTarget() {
        let first = SkipPlanner.plan(seconds: 10, nowPlaying: item(), pending: nil, at: now)
        guard case .seek(let target) = first else { Issue.record("no seek"); return }
        let pending = PendingSeek(target: target, issuedAt: now, bundleID: "com.example.player", title: "Sample")
        // The player still reports 100.
        let later = now.addingTimeInterval(0.3)
        #expect(SkipPlanner.plan(seconds: 10, nowPlaying: item(), pending: pending, at: later) == .seek(to: 120))
    }

    @Test func pendingEndsWhenThePlayerReportsTheTarget() {
        let pending = PendingSeek(target: 110, issuedAt: now, bundleID: "com.example.player", title: "Sample")
        let later = now.addingTimeInterval(0.5)
        let reported = item(elapsed: 110.4, stamp: later)
        #expect(!pending.isOutstanding(nowPlaying: reported, at: later))
        #expect(SkipPlanner.plan(seconds: 10, nowPlaying: reported, pending: pending, at: later) == .seek(to: 120.4))
    }

    @Test func pendingExpiresAfterThreeSeconds() {
        let pending = PendingSeek(target: 110, issuedAt: now, bundleID: "com.example.player", title: "Sample")
        #expect(pending.isOutstanding(nowPlaying: item(), at: now.addingTimeInterval(2.9)))
        #expect(!pending.isOutstanding(nowPlaying: item(), at: now.addingTimeInterval(3.1)))
    }

    @Test func pendingOfAnotherItemIsIgnored() {
        let pending = PendingSeek(target: 110, issuedAt: now, bundleID: "com.example.player", title: "Other")
        #expect(!pending.isOutstanding(nowPlaying: item(), at: now))
        #expect(SkipPlanner.plan(seconds: 10, nowPlaying: item(), pending: pending, at: now) == .seek(to: 110))
    }

    @Test func liveStreamSkipsByInterval() {
        let live = item(elapsed: nil, duration: nil, rate: 1)
        #expect(SkipPlanner.plan(seconds: 10, nowPlaying: live, pending: nil, at: now) == .skip(seconds: 10))
        #expect(SkipPlanner.plan(seconds: -10, nowPlaying: live, pending: nil, at: now) == .skip(seconds: -10))
    }

    @Test func unknownPositionSkipsByInterval() {
        let plan = SkipPlanner.plan(seconds: 10, nowPlaying: item(elapsed: nil), pending: nil, at: now)
        #expect(plan == .skip(seconds: 10))
    }

    @Test func refusesDuringAnAd() {
        let plan = SkipPlanner.plan(seconds: 10, nowPlaying: item(ad: true), pending: nil, at: now)
        #expect(plan == .refuse("Can’t skip an ad"))
    }

    @Test func refusesWithNothingPlaying() {
        #expect(SkipPlanner.plan(seconds: 10, nowPlaying: nil, pending: nil, at: now) == .refuse("Nothing is playing"))
    }
}
