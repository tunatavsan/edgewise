import AppKit
import EdgewiseCore

/// The Preview button in Settings: every part of the HUD, live on screen, in one short sequence with invented data.
/// The volume slides in and follows a finger, its output changes to AirPods; brightness climbs to the wall, is pulled
/// past it and the XDR boost snaps in; a song card rises and two skip taps count up; the top strip drops and its
/// preview glides to the left half; two corner toasts. Only the HUD is shown: no level, song or window changes.
@MainActor enum HUDPreview {
    private static var running: Task<Void, Never>?

    /// Plays the sequence through `send`, from the start; a sequence already playing stops.
    static func play(_ send: @escaping @MainActor (HUDUpdate) -> Void) {
        running?.cancel()
        let steps = script(now: Date(), visible: (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame)
        running = Task {
            let clock = ContinuousClock()
            let start = clock.now
            for step in steps {
                try? await clock.sleep(until: start + .milliseconds(Int(step.at * 1000)))
                if Task.isCancelled { return }
                send(step.update)
            }
        }
    }

    /// The sequence: each update and when it goes, seconds from the start.
    static func script(now: Date, visible: CGRect?) -> [(at: Double, update: HUDUpdate)] {
        let fixtures = HUDFixtures.self
        var steps: [(at: Double, update: HUDUpdate)] = []
        func ease(_ share: Double) -> Double { share * share * (3 - 2 * share) }
        func ramp(from start: Double, to end: Double, _ make: (Double) -> HUDUpdate) {
            for time in stride(from: start, through: end, by: 1.0 / 60) {
                steps.append((time, make(ease((time - start) / max(end - start, 0.001)))))
            }
        }

        // Volume, from the right edge: a touch, a slide up, the output changing.
        steps.append((0, .level(fixtures.volume(0.4, phase: .peek))))
        ramp(from: 0.25, to: 0.85) { .level(fixtures.volume(0.4 + 0.22 * $0)) }
        steps.append((1.3, .level(fixtures.volume(0.62, output: fixtures.airPods))))
        steps.append((2.2, .hide(immediately: true)))

        // Brightness, from the left edge: up to the wall, pulled past it, the boost.
        ramp(from: 2.4, to: 2.9) { share in
            let level = 0.55 + 0.45 * share
            return .level(fixtures.brightness(level, nits: fixtures.nits(level: level)))
        }
        ramp(from: 3.0, to: 3.3) { .level(fixtures.brightness(1, nits: 500, stretch: $0)) }
        ramp(from: 3.32, to: 3.9) { share in
            let boost = 0.64 * share
            return .level(fixtures.brightness(1, nits: fixtures.nits(level: 1, boost: boost), boost: boost))
        }
        steps.append((4.6, .hide(immediately: true)))

        // The song card above the Dock, then two skip taps.
        var song = fixtures.song
        song.timestamp = now.addingTimeInterval(4.8)
        steps.append((4.8, .media(MediaHUD(item: song, reason: .changed))))
        let elapsed = song.elapsed ?? 0
        steps.append((6.0, .media(MediaHUD(item: song, reason: .skipped(total: 10), targetPosition: elapsed + 1.2 + 10))))
        steps.append(
            (6.35, .media(MediaHUD(item: song, reason: .skipped(total: 20), targetPosition: elapsed + 1.55 + 20))))

        // Window placement under the notch: the preview glides from the whole screen to the left half.
        if let visible {
            func placement(_ selected: Int, _ lead: Double, _ phase: ScrubHUD.Phase) -> HUDUpdate {
                .placement(fixtures.placement(selected: selected, lead: lead, phase: phase, visible: visible))
            }
            steps.append((7.4, placement(1, 0, .armed)))
            for (offset, (selected, lead)) in [(1, -0.15), (1, -0.3), (1, -0.45), (0, 0.4), (0, 0.2), (0, 0)].enumerated()
            {
                steps.append((7.9 + Double(offset) * 0.06, placement(selected, lead, .scrubbing)))
            }
            steps.append((9.0, placement(0, 0, .committed)))
        }

        // Corner toasts, one after the other (a new toast replaces the one standing).
        steps.append((9.5, .toast(ActionToast(symbol: "speaker.slash.fill", title: "Muted", corner: .topRight))))
        steps.append(
            (11.1, .toast(ActionToast(symbol: "rectangle.3.group", title: "Mission Control", corner: .topLeft))))
        return steps.sorted { $0.at < $1.at }
    }
}
