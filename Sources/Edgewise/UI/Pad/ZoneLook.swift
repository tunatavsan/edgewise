import EdgewiseCore
import SwiftUI

/// How a zone reads on the glass and in the inspector: its hue, glyph and words, from what it is set to do.
struct ZoneLook: Equatable {
    struct Mark: Equatable {
        var symbol: String
        var label: String
    }

    var category: ActionCategory
    /// The etched mark; the flick has one for each direction, drawn at its end of the strip.
    var marks: [Mark]
    /// False when the zone is turned off: its mark is etched fainter and it never lights.
    var active: Bool
    /// What it does, in words ("Play or pause", "Volume", "Off").
    var summary: String
    /// An app's icon stands in for the glyph of an Open app action.
    var appBundleID: String?

    @MainActor static func make(_ zone: PadZone, settings: EdgewiseSettings) -> ZoneLook {
        let skip = settings.media.skipSeconds
        func bound(_ trigger: Trigger, on: Bool) -> ZoneLook {
            let action = settings.bindings[trigger]
            var bundleID: String?
            if case .openApp(let id) = action { bundleID = id }
            let active = on && action != .none
            return ZoneLook(
                category: active ? ActionStyle.category(action) : .none,
                marks: [
                    Mark(
                        symbol: active ? ActionStyle.symbol(action, skipSeconds: skip) : "circle.slash",
                        label: on ? ActionStyle.shortTitle(action, skipSeconds: skip) : "Off")
                ],
                active: active, summary: on ? ActionStyle.title(action, skipSeconds: skip) : "Off",
                appBundleID: active ? bundleID : nil)
        }
        switch zone {
        case .edge(let edge):
            let action = settings.edges.action(for: edge)
            return ZoneLook(
                category: action.category, marks: [Mark(symbol: action.symbol, label: action.title)],
                active: action != .off, summary: action.title)
        case .bottom(let bottom):
            return bound(bottom.trigger, on: settings.bottom.taps)
        case .flick:
            let left = settings.bindings[.bottomFlickLeft], right = settings.bindings[.bottomFlickRight]
            let on = settings.bottom.flicks && (left != .none || right != .none)
            let category = [left, right].map(ActionStyle.category).first { $0 != .none } ?? .none
            let marks = [left, right].map {
                Mark(symbol: ActionStyle.symbol($0, skipSeconds: skip), label: ActionStyle.shortTitle($0, skipSeconds: skip))
            }
            let summary =
                on
                ? "\(ActionStyle.shortTitle(left, skipSeconds: skip)) · \(ActionStyle.shortTitle(right, skipSeconds: skip))"
                : "Off"
            return ZoneLook(category: on ? category : .none, marks: marks, active: on, summary: summary)
        case .top:
            let mode = settings.top.mode
            return ZoneLook(
                category: mode == .off ? .none : .switching, marks: [Mark(symbol: mode.symbol, label: mode.title)],
                active: mode != .off, summary: mode.title)
        case .corner(let corner):
            return bound(corner.trigger, on: settings.corners.enabled)
        }
    }

    @MainActor static func categories(_ settings: EdgewiseSettings) -> [PadZone: ActionCategory] {
        Dictionary(uniqueKeysWithValues: PadZone.all.map { ($0, make($0, settings: settings).category) })
    }
}
