import EdgewiseCore
import Observation
import SwiftUI

/// What the HUD's views draw, one property per part. The controller writes a frame of the timeline into it at each
/// display frame, and only the parts that changed: a level tick re-evaluates that level's view and nothing else.
@MainActor @Observable final class HUDStage {
    var screen = HUDScreen.sample
    var look = HUDLook()
    var calm = false
    // Each part keeps its last frame after it leaves, hidden, so its view and glass are built once and not again at
    // every entrance: building them cost one to three frames at 120 Hz (`--preview-hud`). A hidden part draws nothing
    // and is not re-evaluated, and the whole overlay is ordered out once nothing is up.
    var left: LevelFrame?
    var right: LevelFrame?
    var card: CardFrame?
    var placement: PlacementFrame?
    var scrub: ScrubFrame?
    var leftUp = false
    var rightUp = false
    var cardUp = false
    var placementUp = false
    var scrubUp = false
    /// Toasts by slot (`id` modulo the slot count): at most three stand at once and their ids follow each other, so
    /// two never share a slot, and each slot's view is reused.
    var toasts: [ToastFrame?] = Array(repeating: nil, count: HUDStage.toastSlots)
    var toastsUp: [Bool] = Array(repeating: false, count: HUDStage.toastSlots)
    static let toastSlots = 3

    func show(_ frame: HUDFrame) {
        if let next = frame.left, left != next { left = next }
        if leftUp != (frame.left != nil) { leftUp = frame.left != nil }
        if let next = frame.right, right != next { right = next }
        if rightUp != (frame.right != nil) { rightUp = frame.right != nil }
        if let next = frame.card, card != next { card = next }
        if cardUp != (frame.card != nil) { cardUp = frame.card != nil }
        if let next = frame.placement, placement != next { placement = next }
        if placementUp != (frame.placement != nil) { placementUp = frame.placement != nil }
        if let next = frame.scrub, scrub != next { scrub = next }
        if scrubUp != (frame.scrub != nil) { scrubUp = frame.scrub != nil }
        var slots = toasts
        var up = Array(repeating: false, count: Self.toastSlots)
        for toast in frame.toasts {
            let slot = toast.id % Self.toastSlots
            slots[slot] = toast
            up[slot] = true
        }
        if slots != toasts { toasts = slots }
        if up != toastsUp { toastsUp = up }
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
        if let frame = stage.placement {
            PlacementPreview(frame: frame, screen: stage.screen, calm: stage.calm).opacity(stage.placementUp ? 1 : 0)
        }
    }
}

private struct LevelLayer: View {
    let stage: HUDStage
    let side: HUDSide

    var body: some View {
        if let frame = side == .left ? stage.left : stage.right {
            LevelView(frame: frame, screen: stage.screen, calm: stage.calm)
                .opacity((side == .left ? stage.leftUp : stage.rightUp) ? 1 : 0)
        }
    }
}

private struct CardLayer: View {
    let stage: HUDStage

    var body: some View {
        if let frame = stage.card {
            CardView(frame: frame, screen: stage.screen, calm: stage.calm).opacity(stage.cardUp ? 1 : 0)
        }
    }
}

private struct TopLayer: View {
    let stage: HUDStage

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let frame = stage.placement {
                PlacementView(frame: frame, screen: stage.screen, calm: stage.calm).opacity(stage.placementUp ? 1 : 0)
            }
            if let frame = stage.scrub {
                ScrubView(frame: frame, screen: stage.screen, calm: stage.calm).opacity(stage.scrubUp ? 1 : 0)
            }
        }
    }
}

private struct ToastLayer: View {
    let stage: HUDStage

    var body: some View {
        // The card is read only while a toast is up, so the card's ticks do not wake this layer otherwise.
        let cardTop =
            stage.toastsUp.contains(true) && stage.cardUp
            ? stage.card.map { card in stage.screen.card.minY + CGFloat(1 - Ramp.unit(card.rise)) * 40 } : nil
        ZStack(alignment: .topLeading) {
            ForEach(0..<HUDStage.toastSlots, id: \.self) { slot in
                if let toast = stage.toasts[slot] {
                    ToastView(frame: toast, screen: stage.screen, cardTop: cardTop, calm: stage.calm)
                        .opacity(stage.toastsUp[slot] ? 1 : 0)
                }
            }
        }
    }
}
