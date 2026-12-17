import EdgewiseCore
import Observation
import SwiftUI

/// What the HUD's views draw: the island, and one property per content. The controller writes a frame of the
/// timeline into it at each display frame, and only what changed: a level tick re-evaluates that level's view and
/// nothing else, and the island's surface only while its size or place moves.
@MainActor @Observable final class HUDStage {
    var screen = HUDScreen.sample
    var look = HUDLook()
    var calm = false
    // Each content keeps its last frame after it leaves, hidden, so its view is built once and not again at every
    // appearance: building views cost one to three frames at 120 Hz (`--preview-hud`). A hidden content draws nothing
    // and is not re-evaluated, and the whole overlay is ordered out once nothing is up.
    var island: IslandFrame?
    var islandUp = false
    var outline: OutlineFrame?
    var outlineUp = false
    var volume: LevelFrame?
    var volumeUp = false
    var brightness: LevelFrame?
    var brightnessUp = false
    var card: CardFrame?
    var cardUp = false
    var placement: PlacementFrame?
    var placementUp = false
    var scrub: ScrubFrame?
    var scrubUp = false
    var toasts: [ToastFrame?] = [nil, nil]
    var toastsUp = [false, false]

    func show(_ frame: HUDFrame) {
        if let next = frame.island, island != next { island = next }
        if islandUp != (frame.island != nil) { islandUp = frame.island != nil }
        if let next = frame.outline, outline != next { outline = next }
        if outlineUp != (frame.outline != nil) { outlineUp = frame.outline != nil }
        if let next = frame.volume, volume != next { volume = next }
        if volumeUp != (frame.volume != nil) { volumeUp = frame.volume != nil }
        if let next = frame.brightness, brightness != next { brightness = next }
        if brightnessUp != (frame.brightness != nil) { brightnessUp = frame.brightness != nil }
        if let next = frame.card, card != next { card = next }
        if cardUp != (frame.card != nil) { cardUp = frame.card != nil }
        if let next = frame.placement, placement != next { placement = next }
        if placementUp != (frame.placement != nil) { placementUp = frame.placement != nil }
        if let next = frame.scrub, scrub != next { scrub = next }
        if scrubUp != (frame.scrub != nil) { scrubUp = frame.scrub != nil }
        var slots = toasts
        for slot in 0..<2 { if let next = frame.toasts[slot] { slots[slot] = next } }
        if slots != toasts { toasts = slots }
        let up = frame.toasts.map { $0 != nil }
        if up != toastsUp { toastsUp = up }
        if calm != frame.calm { calm = frame.calm }
    }
}

/// The whole HUD on one screen: the island above the Dock, and window placement's outline where the window will land,
/// over a clear, click-through overlay.
struct HUDStageView: View {
    let stage: HUDStage

    var body: some View {
        ZStack(alignment: .topLeading) {
            OutlineLayer(stage: stage)
            IslandLayer(stage: stage)
        }
        .frame(width: stage.screen.size.width, height: stage.screen.size.height, alignment: .topLeading)
        .environment(\.hudLook, stage.look)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct OutlineLayer: View {
    let stage: HUDStage

    var body: some View {
        if let outline = stage.outline {
            PlacementOutline(frame: outline, screen: stage.screen).opacity(stage.outlineUp ? 1 : 0)
        }
    }
}

/// The island: one glass surface, its bottom a small gap above the Dock, centred on the screen. It takes the size of
/// what it shows; the contents sit in its middle, each at its own size, clipped to the outline while it morphs.
private struct IslandLayer: View {
    let stage: HUDStage

    var body: some View {
        if let island = stage.island {
            let screen = stage.screen
            let shape = HUDShape(radius: island.radius)
            let size = island.size
            let centre = CGPoint(
                x: screen.islandCentre + island.shift, y: screen.islandBottom + island.lift - size.height / 2)
            IslandContents(stage: stage)
                .frame(width: size.width, height: size.height)
                .clipShape(shape)
                .hudGlass(
                    shape,
                    sample: .at(
                        centre: centre, size: size, scale: CGSize(width: island.scale, height: island.scale),
                        anchor: .bottom))
                // It grows from its bottom middle, where it stands on the Dock.
                .scaleEffect(island.scale, anchor: .bottom)
                .opacity(stage.islandUp ? island.opacity : 0)
                .position(centre)
        }
    }
}

/// Every content, each in its own view that reads only its own frame, so the island's motion never re-evaluates them
/// and a content's tick never re-evaluates the island.
private struct IslandContents: View {
    let stage: HUDStage

    var body: some View {
        ZStack {
            LevelSlot(stage: stage, volume: true)
            LevelSlot(stage: stage, volume: false)
            CardSlot(stage: stage)
            PlacementSlot(stage: stage)
            ScrubSlot(stage: stage)
            ToastSlot(stage: stage, slot: 0)
            ToastSlot(stage: stage, slot: 1)
        }
    }
}

private struct LevelSlot: View {
    let stage: HUDStage
    let volume: Bool

    var body: some View {
        if let frame = volume ? stage.volume : stage.brightness {
            LevelView(frame: frame, calm: stage.calm)
                .contentPresence(frame.presence, up: volume ? stage.volumeUp : stage.brightnessUp)
        }
    }
}

private struct CardSlot: View {
    let stage: HUDStage

    var body: some View {
        if let frame = stage.card {
            CardView(frame: frame, calm: stage.calm, running: stage.cardUp && stage.islandUp)
                .contentPresence(frame.presence, up: stage.cardUp)
        }
    }
}

private struct PlacementSlot: View {
    let stage: HUDStage

    var body: some View {
        if let frame = stage.placement {
            PlacementView(frame: frame, calm: stage.calm).contentPresence(frame.presence, up: stage.placementUp)
        }
    }
}

private struct ScrubSlot: View {
    let stage: HUDStage

    var body: some View {
        if let frame = stage.scrub {
            ScrubView(frame: frame, calm: stage.calm).contentPresence(frame.presence, up: stage.scrubUp)
        }
    }
}

private struct ToastSlot: View {
    let stage: HUDStage
    let slot: Int

    var body: some View {
        if let frame = stage.toasts[slot] {
            ToastView(frame: frame).contentPresence(frame.presence, up: stage.toastsUp[slot])
        }
    }
}

extension View {
    /// A content coming onto the island or fading off it: in focus and whole when shown, blurred and faded on its way.
    func contentPresence(_ presence: ContentPresence, up: Bool) -> some View {
        blur(radius: presence.blur)
            .scaleEffect(presence.scale)
            .opacity(up ? presence.opacity : 0)
    }
}
