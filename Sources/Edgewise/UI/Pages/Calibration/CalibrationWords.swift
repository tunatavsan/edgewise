import EdgewiseCore
import SwiftUI

/// What the calibration page says and shows for each step and target: one place for its words, glyphs and tints.
@MainActor enum CalibrationWords {
    // MARK: Steps

    /// The glyph of a step, as the drawing marks the same gesture.
    static func symbol(_ step: CalibrationStep, settings: EdgewiseSettings) -> String {
        switch step {
        case .rightEdge: settings.edges.right.symbol
        case .leftEdge: settings.edges.left.symbol
        case .bottomTaps: "hand.tap.fill"
        case .bottomFlicks: "arrow.left.and.right"
        case .topScrub: settings.top.mode == .off ? TopMode.appSwitcher.symbol : settings.top.mode.symbol
        case .cornerTaps: "rectangle.inset.topleft.filled"
        case .pointer: "cursorarrow.motionlines"
        case .typing: "keyboard.fill"
        }
    }

    /// The tint of what the step's gesture does; ordinary use is neutral.
    static func category(_ step: CalibrationStep, settings: EdgewiseSettings) -> ActionCategory {
        func first(_ triggers: [Trigger]) -> ActionCategory {
            triggers.map { ActionStyle.category(settings.bindings[$0]) }.first { $0 != .none } ?? .none
        }
        switch step {
        case .rightEdge: return settings.edges.right.category
        case .leftEdge: return settings.edges.left.category
        case .bottomTaps: return first([.bottomMiddleTap, .bottomLeftTap, .bottomRightTap])
        case .bottomFlicks: return first([.bottomFlickRight, .bottomFlickLeft])
        case .topScrub: return .navigation
        case .cornerTaps: return first([.topLeftDoubleTap, .topRightDoubleTap])
        case .pointer, .typing: return .none
        }
    }

    /// One line on what the step asks for, for the list before starting.
    static func summary(_ step: CalibrationStep) -> String {
        switch step {
        case .rightEdge, .leftEdge: "Slide up and down along the edge"
        case .bottomTaps: "Tap the left, middle and right of the bottom strip"
        case .bottomFlicks: "Flick right, then left, just above the strip"
        case .topScrub: "Rest a finger at the top, then slide sideways"
        case .cornerTaps: "Double-tap each top corner"
        case .pointer: "Click, drag and scroll as you usually do"
        case .typing: "Type a short sentence, hands resting as usual"
        }
    }

    /// "6 tries", "20 s".
    static func amount(_ step: CalibrationStep, settings: EdgewiseSettings) -> String? {
        if let seconds = step.duration { return "\(Int(seconds)) s" }
        let count = step.targets(for: settings).count
        return count > 0 ? "\(count) tries" : nil
    }

    /// About how long the steps take, in whole minutes: a gesture step takes some 12 s with its pauses.
    static func minutes(_ steps: [CalibrationStep]) -> Int {
        let seconds = steps.reduce(0.0) { $0 + ($1.duration ?? 12) }
        return max(1, Int((seconds / 60).rounded()))
    }

    // MARK: Targets

    /// The zone a target asks the user to touch.
    static func zone(_ target: CalibrationTarget) -> PadZone {
        switch target {
        case .edgeSlide(let edge): .edge(edge)
        case .bottomTap(let zone): .bottom(zone)
        case .bottomFlick: .flick
        case .topScrub: .top
        case .cornerDoubleTap(let corner): .corner(corner)
        }
    }

    /// The instruction for the current attempt, in one sentence.
    static func instruction(_ step: CalibrationStep, target: CalibrationTarget?) -> String {
        if let target {
            switch target {
            case .edgeSlide(let edge): return "Slide up and down along the \(edge == .left ? "left" : "right") edge"
            case .bottomTap(.middle): return "Tap the middle of the bottom strip"
            case .bottomTap(let zone): return "Tap the \(zone == .left ? "left" : "right") end of the bottom strip"
            case .bottomFlick(let direction): return "Flick \(direction == .left ? "left" : "right"), just above the bottom strip"
            case .topScrub: return "Rest a finger at the top edge, then slide sideways"
            case .cornerDoubleTap(let corner): return "Double-tap the \(corner == .topLeft ? "top-left" : "top-right") corner"
            }
        }
        switch step {
        case .pointer: return "Use the pointer as usual: click, drag, scroll"
        case .typing: return "Type the sentence below"
        default: return "Step done"
        }
    }

    /// A second, quieter line: how to do it well.
    static func hint(_ step: CalibrationStep, target: CalibrationTarget?, settings: EdgewiseSettings) -> String {
        if let target {
            switch target {
            case .edgeSlide(let edge):
                let action = settings.edges.action(for: edge)
                return "Start right at the edge, as you would to change the \(action.title.lowercased())."
            case .bottomTap: return "One light tap, then lift."
            case .bottomFlick: return "A short, quick flick. Start low, close to the strip."
            case .topScrub: return "Wait for the tick, then slide. Lift to finish."
            case .cornerDoubleTap: return "Two quick taps, close together."
            }
        }
        switch step {
        case .pointer:
            return "Move across the whole pad, near the edges too. Edgewise counts what it would have done by mistake."
        case .typing:
            return "Keep your hands where they usually rest. Edgewise counts what it would have done by mistake."
        default:
            return "Get ready for the next one."
        }
    }

    // MARK: Attempts

    struct ChipLook {
        var symbol: String
        var label: String
        var detail: String?
        var tint: Color
    }

    static func chip(_ outcome: CalibrationAttempt.Outcome) -> ChipLook {
        switch outcome {
        case .hit: ChipLook(symbol: "checkmark", label: "Got it", tint: Palette.positive)
        case .missed(let reason): ChipLook(symbol: "xmark", label: "Missed", detail: reason, tint: Palette.caution)
        case .falseTrigger(let gesture):
            ChipLook(symbol: "exclamationmark", label: "Mistake", detail: gesture, tint: Palette.critical)
        }
    }
}
