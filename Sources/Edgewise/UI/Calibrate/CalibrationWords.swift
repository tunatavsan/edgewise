import EdgewiseCore
import SwiftUI

/// What calibration says and shows for each step and target: one place for its words, glyphs and hues.
@MainActor enum CalibrationWords {
    // MARK: Steps

    static func symbol(_ step: CalibrationStep, settings: EdgewiseSettings) -> String {
        switch step {
        case .rightEdge: settings.edges.right == .off ? EdgeAction.volume.symbol : settings.edges.right.symbol
        case .leftEdge: settings.edges.left == .off ? EdgeAction.brightness.symbol : settings.edges.left.symbol
        case .bottomTaps: "hand.tap.fill"
        case .bottomFlicks: "arrow.left.and.right"
        case .topScrub: settings.top.mode == .off ? TopMode.appSwitcher.symbol : settings.top.mode.symbol
        case .cornerTaps: "square.grid.2x2"
        case .pointer: "cursorarrow.motionlines"
        case .typing: "keyboard"
        }
    }

    /// The hue of what the step's gesture does; ordinary use is neutral.
    static func category(_ step: CalibrationStep, settings: EdgewiseSettings) -> ActionCategory {
        func first(_ triggers: [Trigger]) -> ActionCategory {
            triggers.map { ActionStyle.category(settings.bindings[$0]) }.first { $0 != .none } ?? .none
        }
        switch step {
        case .rightEdge: return settings.edges.right.category
        case .leftEdge: return settings.edges.left.category
        case .bottomTaps: return first([.bottomMiddleTap, .bottomLeftTap, .bottomRightTap])
        case .bottomFlicks: return first([.bottomFlickRight, .bottomFlickLeft])
        case .topScrub: return .switching
        case .cornerTaps: return first([.topLeftDoubleTap, .topRightDoubleTap])
        case .pointer, .typing: return .none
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

    /// The instruction for the current attempt, in one short sentence.
    static func instruction(_ step: CalibrationStep, target: CalibrationTarget?) -> String {
        if let target {
            switch target {
            case .edgeSlide(let edge): return "Slide along the \(edge == .left ? "left" : "right") edge"
            case .bottomTap(.middle): return "Tap the middle of the bottom strip"
            case .bottomTap(let zone): return "Tap the \(zone == .left ? "left" : "right") end of the bottom strip"
            case .bottomFlick(let direction): return "Flick \(direction == .left ? "left" : "right") along the bottom"
            case .topScrub: return "Rest at the top edge, then slide"
            case .cornerDoubleTap(let corner): return "Double-tap the \(corner == .topLeft ? "top-left" : "top-right") corner"
            }
        }
        switch step {
        case .pointer: return "Use the trackpad as you always do"
        case .typing: return "Type the sentence below"
        default: return "Step done"
        }
    }

    /// A quieter line: how to do it well.
    static func hint(_ step: CalibrationStep, target: CalibrationTarget?, settings: EdgewiseSettings) -> String {
        if let target {
            switch target {
            case .edgeSlide(let edge):
                let action = settings.edges.action(for: edge)
                let what = action == .off ? "a level" : "the \(action.title.lowercased())"
                return "Up or down, starting right at the edge, as you would to change \(what)."
            case .bottomTap: return "One light tap, then lift."
            case .bottomFlick: return "A short, quick sideways flick, low on the trackpad. Starting in the tap strip is fine."
            case .topScrub: return "Wait for the tick, then slide sideways. Lift to finish."
            case .cornerDoubleTap: return "Two quick taps, close together."
            }
        }
        switch step {
        case .pointer: return "Click, drag and scroll, near the edges too. Edgewise counts what it would have done by mistake."
        case .typing: return "Keep your hands where they usually rest. Edgewise counts what it would have done by mistake."
        default: return "Get ready for the next one."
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
        case .hit: ChipLook(symbol: "checkmark", label: "Got it", tint: Signal.positive)
        case .missed(let reason): ChipLook(symbol: "xmark", label: "Missed", detail: reason, tint: Signal.caution)
        case .falseTrigger(let gesture):
            ChipLook(symbol: "exclamationmark", label: "Mistake", detail: gesture, tint: Signal.critical)
        }
    }

    /// What a target asks for, as a noun for the counter ("Slide 2 of 6").
    static func noun(_ step: CalibrationStep) -> String {
        switch step {
        case .rightEdge, .leftEdge: "Slide"
        case .bottomTaps: "Tap"
        case .bottomFlicks: "Flick"
        case .topScrub: "Slide"
        case .cornerTaps: "Double tap"
        case .pointer, .typing: "Try"
        }
    }
}
