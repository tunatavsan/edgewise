import AppKit
import EdgewiseCore

/// The Preview button in Settings: every content of the HUD island, live on screen, in one short sequence with
/// invented data. The volume comes up and follows a finger, its output changes to AirPods; brightness climbs to the
/// wall, is pulled past it and the XDR boost comes on; the card replaces it, two skip taps count up and a flick moves
/// to the next song; two toasts; the sound output switcher; window placement with the engine's eight slots, its
/// outline gliding across the screen to the restore slot. The island stays up from the first update to the last and morphs between
/// them. Only the HUD is shown: no level, song or window changes.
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

    /// The sequence: each update and when it goes, seconds from the start. It ends by 12.8 s.
    static func script(now: Date, visible: CGRect?) -> [(at: Double, update: HUDUpdate)] {
        let fixtures = HUDFixtures.self
        var steps: [(at: Double, update: HUDUpdate)] = []
        func ease(_ share: Double) -> Double { share * share * (3 - 2 * share) }
        func ramp(from start: Double, to end: Double, _ make: (Double) -> HUDUpdate) {
            for time in stride(from: start, through: end, by: 1.0 / 60) {
                steps.append((time, make(ease((time - start) / max(end - start, 0.001)))))
            }
        }

        // Volume: a touch, a slide up, the output changing to AirPods, the finger lifting.
        steps.append((0, .level(fixtures.volume(0.4, phase: .peek))))
        ramp(from: 0.25, to: 0.85) { .level(fixtures.volume(0.4 + 0.22 * $0)) }
        steps.append((1.3, .level(fixtures.volume(0.62, output: fixtures.airPods))))
        steps.append((1.6, .hide(immediately: false)))

        // Brightness: up to the wall, pulled past it, the boost.
        ramp(from: 2.0, to: 2.5) { share in
            let level = 0.55 + 0.45 * share
            return .level(fixtures.brightness(level, nits: fixtures.nits(level: level)))
        }
        ramp(from: 2.6, to: 2.9) { .level(fixtures.brightness(1, nits: 500, stretch: $0)) }
        ramp(from: 2.92, to: 3.5) { share in
            let boost = 0.64 * share
            return .level(fixtures.brightness(1, nits: fixtures.nits(level: 1, boost: boost), boost: boost))
        }
        steps.append((3.8, .hide(immediately: false)))

        // The song card, two skip taps, then a flick to the next song.
        var song = fixtures.song
        song.timestamp = now.addingTimeInterval(4.1)
        steps.append((4.1, .media(MediaHUD(item: song, reason: .changed))))
        let elapsed = song.elapsed ?? 0
        steps.append((5.2, .media(MediaHUD(item: song, reason: .skipped(total: 10), targetPosition: elapsed + 1.1 + 10))))
        steps.append(
            (5.55, .media(MediaHUD(item: song, reason: .skipped(total: 20), targetPosition: elapsed + 1.45 + 20))))
        var next = fixtures.nextSong
        next.timestamp = now.addingTimeInterval(6.6)
        steps.append((6.6, .media(MediaHUD(item: next, reason: .next, side: 1))))

        // Two toasts; the corner a double tap names is not where they show: every toast is in the island.
        steps.append((7.8, .toast(ActionToast(symbol: "speaker.slash.fill", title: "Muted", corner: .topRight))))
        steps.append(
            (8.7, .toast(ActionToast(symbol: "moon.fill", title: "Do Not Disturb", failure: "Needs Accessibility access"))))

        // The sound output switcher: rest, slide one step, lift.
        func outputs(_ selected: Int, _ lead: Double, _ phase: ScrubHUD.Phase) -> HUDUpdate {
            .scrub(ScrubHUD(items: fixtures.outputs, selected: selected, lead: lead, phase: phase))
        }
        steps.append((9.6, outputs(0, 0, .armed)))
        for (offset, (selected, lead)) in [(0, 0.2), (0, 0.4), (1, -0.3), (1, -0.1), (1, 0)].enumerated() {
            steps.append((9.9 + Double(offset) * 0.06, outputs(selected, lead, .scrubbing)))
        }
        steps.append((10.3, outputs(1, 0, .committed)))

        // Window placement: the engine's eight slots, for a window Edgewise had put in the left half, so that slot is
        // restore. From fill the finger leans left step by step, on to the left third and back to restore, and lifts.
        // The outline glides over the screen from the whole area to each layout and back to the window's earlier frame.
        if let visible {
            func placement(_ selected: Int, _ lead: Double, _ phase: ScrubHUD.Phase) -> HUDUpdate {
                .placement(
                    fixtures.placement(
                        fixtures.restoreStrip, selected: selected, lead: lead, phase: phase, visible: visible))
            }
            let start = fixtures.stripStart
            steps.append((10.45, placement(start, 0, .armed)))
            let path: [(Double, Int, Double)] = [
                (10.75, start, -0.2), (10.81, start, -0.4), (10.87, start - 1, 0.35), (10.93, start - 1, 0.1),
                (11.05, start - 1, 0), (11.35, start - 1, -0.25), (11.41, start - 2, 0.35), (11.47, start - 2, 0.1),
                (11.53, start - 2, 0), (11.8, start - 2, -0.3), (11.86, start - 3, 0.3), (11.92, start - 3, 0),
                (12.1, start - 3, 0.3), (12.16, start - 2, -0.3), (12.22, start - 2, 0),
            ]
            for (time, selected, lead) in path { steps.append((time, placement(selected, lead, .scrubbing))) }
            steps.append((12.5, placement(start - 2, 0, .committed)))
        }
        return steps.sorted { $0.at < $1.at }
    }
}
