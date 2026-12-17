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

        // Window placement: the little screen. The finger rests (the middle would fill), leans right and up to the top
        // right quarter, swings over to the left half, down to the bottom left quarter, and lifts there; the lit window
        // and the outline on the screen glide straight from each place to the next.
        if let visible {
            func placement(_ selected: Int, _ x: CGFloat, _ y: CGFloat, _ phase: ScrubHUD.Phase) -> HUDUpdate {
                .placement(
                    fixtures.placement(
                        selected: selected, pointer: CGVector(dx: x, dy: y), phase: phase, visible: visible))
            }
            steps.append((10.45, placement(0, 0, 0, .armed)))
            let path: [(Double, Int, CGFloat, CGFloat)] = [
                (10.75, 0, 0.4, 0.3), (10.85, 0, 0.8, 0.7), (10.95, 6, 1.2, 1.1), (11.05, 6, 1.5, 1.3),
                (11.45, 6, 1.0, 0.8), (11.55, 0, 0.2, 0.3), (11.65, 1, -1.1, 0.1), (11.75, 1, -1.6, 0),
                (12.05, 1, -1.5, -0.6), (12.15, 7, -1.3, -1.2), (12.25, 7, -1.4, -1.4),
            ]
            for (time, selected, x, y) in path { steps.append((time, placement(selected, x, y, .scrubbing))) }
            steps.append((12.6, placement(7, -1.4, -1.4, .committed)))
        }
        return steps.sorted { $0.at < $1.at }
    }
}
