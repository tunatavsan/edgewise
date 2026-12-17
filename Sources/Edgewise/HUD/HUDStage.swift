import EdgewiseCore
import Observation
import SwiftUI

/// What the HUD's views draw, one property per part. The controller writes a frame of the timeline into it at each
/// display frame, and only the parts that changed: a level tick re-evaluates that level's view and nothing else.
@MainActor @Observable final class HUDStage {
    var screen = HUDScreen.sample
    var look = HUDLook()
    var calm = false
    var left: LevelFrame?
    var right: LevelFrame?
    var card: CardFrame?
    var placement: PlacementFrame?
    var scrub: ScrubFrame?
    var toasts: [ToastFrame] = []

    func show(_ frame: HUDFrame) {
        if left != frame.left { left = frame.left }
        if right != frame.right { right = frame.right }
        if card != frame.card { card = frame.card }
        if placement != frame.placement { placement = frame.placement }
        if scrub != frame.scrub { scrub = frame.scrub }
        if toasts != frame.toasts { toasts = frame.toasts }
        if calm != frame.calm { calm = frame.calm }
    }
}

/// The whole HUD on one screen: every part at its place, over a clear, click-through overlay.
struct HUDStageView: View {
    let stage: HUDStage

    var body: some View {
        ZStack(alignment: .topLeading) {
            PreviewLayer(stage: stage)
            LevelLayer(stage: stage, side: .left)
            LevelLayer(stage: stage, side: .right)
            CardLayer(stage: stage)
            TopLayer(stage: stage)
            ToastLayer(stage: stage)
        }
        .frame(width: stage.screen.size.width, height: stage.screen.size.height, alignment: .topLeading)
        .environment(\.hudLook, stage.look)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct PreviewLayer: View {
    let stage: HUDStage

    var body: some View {
        if let frame = stage.placement { PlacementPreview(frame: frame, screen: stage.screen, calm: stage.calm) }
    }
}

private struct LevelLayer: View {
    let stage: HUDStage
    let side: HUDSide

    var body: some View {
        if let frame = side == .left ? stage.left : stage.right {
            LevelView(frame: frame, screen: stage.screen, calm: stage.calm)
        }
    }
}

private struct CardLayer: View {
    let stage: HUDStage

    var body: some View {
        if let frame = stage.card { CardView(frame: frame, screen: stage.screen, calm: stage.calm) }
    }
}

private struct TopLayer: View {
    let stage: HUDStage

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let frame = stage.placement { PlacementView(frame: frame, screen: stage.screen, calm: stage.calm) }
            if let frame = stage.scrub { ScrubView(frame: frame, screen: stage.screen, calm: stage.calm) }
        }
    }
}

private struct ToastLayer: View {
    let stage: HUDStage

    var body: some View {
        // The card is read only while a toast is up, so the card's ticks do not wake this layer otherwise.
        if !stage.toasts.isEmpty {
            let cardTop = stage.card.map { card in stage.screen.card.minY + CGFloat(1 - Ramp.unit(card.rise)) * 40 }
            ZStack(alignment: .topLeading) {
                ForEach(stage.toasts) { toast in
                    ToastView(frame: toast, screen: stage.screen, cardTop: cardTop, calm: stage.calm)
                }
            }
        }
    }
}
