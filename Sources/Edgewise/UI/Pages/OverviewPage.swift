import EdgewiseCore
import SwiftUI

/// The first page: the trackpad live, whether everything works, and what Edgewise just did.
struct OverviewPage: View {
    @Bindable var state: AppState
    let navigator: Navigator

    var body: some View {
        SettingsPage(title: "Overview", subtitle: subtitle, maxWidth: 820) {
            Toggle("Edgewise is on", isOn: $state.settings.enabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .accessibilityLabel("Edgewise is on")
        } content: {
            if let problem = state.health.problem {
                HealthBanner(state: state, problem: problem)
            }
            hero
            HStack(alignment: .top, spacing: Design.Space.xl) {
                StatusGroup(health: state.health)
                    .frame(width: 260)
                RecentGroup(entries: state.recent)
            }
        }
    }

    private var surface: Surface { state.health.trackpad?.surface ?? .macBookPro14 }

    private var subtitle: String {
        guard state.settings.enabled else { return "Paused. Gestures do nothing until you turn Edgewise back on." }
        guard let pad = state.health.trackpad else { return "Waiting for a trackpad." }
        return "\(pad.name) · \(Format.size(surface)). Click a zone to change it."
    }

    private var hero: some View {
        VStack(spacing: Design.Space.l) {
            TrackpadDrawing(
                settings: state.settings, surface: surface, style: .live, levels: state.levels, live: state.live,
                onSelect: { navigator.show($0) })
            ReadoutRow(settings: state.settings, levels: state.levels)
        }
        .frame(maxWidth: 600)
        .padding(.vertical, Design.Space.l)
        .frame(maxWidth: .infinity)
    }
}

/// The levels under the edges they belong to, and the legend between them.
private struct ReadoutRow: View {
    let settings: EdgewiseSettings
    let levels: LevelReadout

    var body: some View {
        HStack(alignment: .center, spacing: Design.Space.m) {
            EdgeReadout(action: settings.edges.left, levels: levels, alignment: .leading)
            Spacer(minLength: Design.Space.s)
            Legend(categories: legendCategories)
            Spacer(minLength: Design.Space.s)
            EdgeReadout(action: settings.edges.right, levels: levels, alignment: .trailing)
        }
    }

    /// The tints the drawing uses, minus the edges' own (their readouts name them).
    private var legendCategories: [ActionCategory] {
        let used = Set(ZoneLook.categories(settings).values)
        let edges: Set<ActionCategory> = [settings.edges.left.category, settings.edges.right.category]
        return ActionCategory.allCases.filter { used.contains($0) && !edges.contains($0) && $0 != .none }
    }
}

private struct EdgeReadout: View {
    let action: EdgeAction
    let levels: LevelReadout
    let alignment: HorizontalAlignment

    var body: some View {
        HStack(spacing: Design.Space.s) {
            if alignment == .trailing { text }
            SymbolDisc(symbol: symbol, tint: action.category.tint, size: 28, dimmed: action == .off)
            if alignment == .leading { text }
        }
        .accessibilityElement(children: .combine)
    }

    private var text: some View {
        VStack(alignment: alignment, spacing: 1) {
            HStack(spacing: Design.Space.xs) {
                Text(value).font(Design.Typeface.readout)
                if action == .brightness, levels.boostOn { Badge(text: "XDR", tint: Palette.brightness) }
            }
            Text(caption).font(Design.Typeface.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var symbol: String {
        if action == .volume, levels.muted { return "speaker.slash.fill" }
        return action.symbol
    }

    private var value: String {
        switch action {
        case .volume:
            if levels.muted { return "Muted" }
            return levels.volume.map(Format.percent) ?? "–"
        case .brightness:
            if let nits = levels.nits { return Format.nits(nits) }
            return levels.brightness.map(Format.percent) ?? "–"
        case .off:
            return "Off"
        }
    }

    private var caption: String {
        switch action {
        case .volume: levels.output ?? "Volume"
        case .brightness: "Brightness"
        case .off: alignment == .leading ? "Left edge" : "Right edge"
        }
    }
}

private struct Legend: View {
    let categories: [ActionCategory]

    var body: some View {
        HStack(spacing: Design.Space.m) {
            ForEach(categories, id: \.self) { category in
                HStack(spacing: 5) {
                    Circle().fill(category.tint).frame(width: 7, height: 7)
                    Text(category.title).font(Design.Typeface.caption).foregroundStyle(.secondary)
                }
            }
        }
        .lineLimit(1)
    }
}

/// A problem in plain words, with the button that fixes it when there is one.
struct HealthBanner: View {
    let state: AppState
    let problem: String

    var body: some View {
        Banner(kind: .caution, title: problem, message: message) {
            if !state.health.accessibility {
                Button("Grant Access…") { state.actions?.requestAccessibility() }
            } else {
                Button("Restart") { state.actions?.restart() }
            }
        }
    }

    private var message: String? {
        if !state.health.accessibility {
            return "Edgewise needs Accessibility to handle the keyboard keys, take back a tap's click and press shortcuts."
        }
        if state.health.trackpad == nil { return "Connect a trackpad, or restart Edgewise if one is connected." }
        return nil
    }
}

private struct StatusGroup: View {
    let health: EngineHealth

    var body: some View {
        SettingsGroup(title: "Status") {
            SettingsRow(title: "Trackpad") {
                StatusLabel(
                    kind: health.trackpad == nil ? .problem : .good, text: health.trackpad == nil ? "Not found" : "Found")
            }
            SettingsRow(title: "Touch input") {
                StatusLabel(
                    kind: health.touchesAvailable ? .good : .problem,
                    text: health.touchesAvailable ? "Working" : "Unavailable")
            }
            SettingsRow(title: "Accessibility") {
                StatusLabel(
                    kind: health.accessibility ? .good : .caution, text: health.accessibility ? "Granted" : "Not granted")
            }
            SettingsRow(title: "Now playing") {
                StatusLabel(kind: health.mediaReader ? .good : .caution, text: health.mediaReader ? "Reading" : "Stopped")
            }
        }
    }
}

private struct RecentGroup: View {
    let entries: [GestureLogEntry]
    static let shown = 8

    var body: some View {
        SettingsGroup(title: "Recent gestures") {
            if entries.isEmpty {
                GroupContent {
                    VStack(spacing: Design.Space.s) {
                        Image(systemName: "hand.tap")
                            .font(.system(size: 22, weight: .regular))
                            .foregroundStyle(.tertiary)
                        Text("Nothing yet").font(Design.Typeface.groupTitle)
                        Text("Slide along an edge or tap the bottom strip. Every gesture, and every touch Edgewise ignored, shows up here.")
                            .font(Design.Typeface.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 300)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Design.Space.l)
                }
            } else {
                TimelineView(.periodic(from: .now, by: 5)) { context in
                    VStack(spacing: 0) {
                        ForEach(Array(entries.prefix(Self.shown).enumerated()), id: \.element.id) { index, entry in
                            if index > 0 {
                                Rectangle().fill(Palette.separator).frame(height: 1)
                                    .padding(.leading, 50)
                            }
                            LogRow(entry: entry, now: context.date)
                        }
                    }
                }
            }
        }
    }
}

private struct LogRow: View {
    let entry: GestureLogEntry
    let now: Date

    var body: some View {
        HStack(spacing: Design.Space.m) {
            SymbolDisc(
                symbol: entry.symbol, tint: ActionCategory.guess(symbol: entry.symbol), size: 26,
                dimmed: !entry.accepted)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title)
                    .font(Design.Typeface.rowTitle)
                    .foregroundStyle(entry.accepted ? .primary : .secondary)
                if let detail = entry.detail {
                    Text(detail).font(Design.Typeface.rowDetail).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: Design.Space.s)
            Text(Format.ago(entry.date, now: now))
                .font(Design.Typeface.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, Design.Space.m)
        .padding(.vertical, Design.Space.s)
        .accessibilityElement(children: .combine)
    }
}

extension ActionCategory {
    /// The tint for a logged gesture, from its symbol: the log carries a symbol, not an action.
    static func guess(symbol: String) -> Color {
        let media = ["play", "pause", "forward", "backward", "gobackward", "goforward"]
        if symbol.hasPrefix("speaker") { return Palette.volume }
        if symbol.hasPrefix("sun") || symbol.hasPrefix("light") { return Palette.brightness }
        if media.contains(where: { symbol.hasPrefix($0) }) { return Palette.media }
        if symbol.hasPrefix("macwindow") || symbol.hasPrefix("rectangle.split") { return Palette.navigation }
        if symbol.hasPrefix("hand.raised") || symbol.hasPrefix("xmark") || symbol.hasPrefix("keyboard") {
            return Palette.neutral
        }
        return Palette.system
    }
}

extension Format {
    static func size(_ surface: Surface) -> String {
        let width = surface.widthMillimetres.formatted(.number.precision(.fractionLength(1)))
        let height = surface.heightMillimetres.formatted(.number.precision(.fractionLength(1)))
        return "\(width) × \(height) mm"
    }
}
