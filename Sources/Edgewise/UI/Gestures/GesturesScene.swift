import EdgewiseCore
import SwiftUI

/// Gestures mode: the trackpad, large, with its zones engraved; click a zone (or touch it on the real trackpad) and
/// the inspector slides in beside it as the trackpad makes room. Under the trackpad, a quiet line of what Edgewise
/// controls right now.
struct GesturesScene: View {
    @Bindable var state: AppState
    @Bindable var navigator: Navigator
    @State private var hovered: PadZone?
    /// How far the inspector is in, 0...1. Animated on its own, so a panel closed mid-way turns around smoothly.
    @State private var presence: Double
    /// The zone the inspector shows: the selection, kept while the panel leaves after the selection is cleared.
    @State private var shownZone: PadZone?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionFrame) private var motionFrame

    init(state: AppState, navigator: Navigator) {
        self.state = state
        self.navigator = navigator
        _presence = State(initialValue: navigator.selection == nil ? 0 : 1)
        _shownZone = State(initialValue: navigator.selection)
    }

    var body: some View {
        let presence = shownPresence
        GeometryReader { proxy in
            let space = Theme.Metrics.inspectorWidth + Theme.Space.two
            let column = CGSize(width: proxy.size.width - space * presence, height: proxy.size.height)
            ZStack(alignment: .topTrailing) {
                padColumn(column)
                    .frame(width: column.width, height: column.height)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Under Reduce Motion the trackpad takes its new place at once; only the panel fades.
                    .transaction(value: presence) { if reduceMotion { $0.animation = nil } }
                if let zone = motionFrame == nil ? shownZone : navigator.selection {
                    ZoneInspector(state: state, navigator: navigator, zone: zone)
                        .frame(width: Theme.Metrics.inspectorWidth)
                        .padding(.vertical, Theme.Space.two)
                        .padding(.trailing, Theme.Space.two)
                        .modifier(PanelPresence(presence: presence, travel: reduceMotion ? 0 : space + Theme.Space.two))
                        .allowsHitTesting(presence > 0.5)
                }
            }
        }
        .background(StudioBackground(focus: UnitPoint(x: 0.5 - 0.14 * presence, y: 0.42)))
        .onChange(of: navigator.selection) { _, selection in
            if let selection { shownZone = selection }
            withAnimation(Motion.panel.animation(reduceMotion: reduceMotion)) {
                self.presence = selection == nil ? 0 : 1
            } completion: {
                if navigator.selection == nil { shownZone = nil }
            }
        }
        .onExitCommand {
            // Escape steps back: out of the action grid first, then out of the zone.
            if navigator.choosing != nil { navigator.choosing = nil } else { navigator.selection = nil }
        }
    }

    /// The inspector's presence, or in a filmstrip frame of it opening, where it is at that moment.
    private var shownPresence: Double {
        guard let motionFrame else { return presence }
        if case .inspectorOpens = motionFrame.scene { return motionFrame.progress(Motion.panel) }
        return navigator.selection == nil ? 0 : 1
    }

    private var surface: Surface { state.health.trackpad?.surface ?? Theme.Metrics.fallbackSurface }
    private var drawn: EdgewiseSettings { navigator.draft ?? state.settings }

    // MARK: The trackpad column

    private func padColumn(_ size: CGSize) -> some View {
        let banner = state.health.problem != nil
        let reserved: CGFloat = 40 + 56 + 76 + (banner ? 64 : 0)
        let aspect = CGFloat(surface.widthMillimetres / surface.heightMillimetres)
        let width = max(320, min(size.width - 2 * Theme.Space.eight, (size.height - reserved) * aspect, 780))
        return VStack(spacing: 0) {
            Spacer(minLength: Theme.Space.four)
            PadView(
                live: state.live, settings: drawn, surface: surface, width: width, selection: navigator.selection,
                selectable: true, showsHandles: true,
                onSelect: { zone in navigator.selection = zone },
                onTouchedZone: { zone in
                    if navigator.mode == .gestures, navigator.draft == nil { navigator.selection = zone }
                },
                onDragHandle: { handle, point, ended in drag(handle, to: point, ended: ended) },
                onHover: { zone in hovered = zone }
            )
            ZStack {
                caption
                    .id(captionKey)
                    .transition(.swap(distance: 3, reduceMotion: reduceMotion))
            }
            .frame(width: width, height: 56)
            .animation(Motion.hover.animation(reduceMotion: reduceMotion), value: captionKey)
            Spacer(minLength: Theme.Space.two)
            if let problem = state.health.problem {
                HealthBanner(state: state, problem: problem)
                    .frame(width: width)
                    .padding(.bottom, Theme.Space.two)
                    .transition(.swap(distance: -10, reduceMotion: reduceMotion))
            }
            LiveStrip(state: state)
                .frame(width: width)
                .padding(.bottom, Theme.Space.three)
        }
        .animation(Motion.panel.animation(reduceMotion: reduceMotion), value: banner)
    }

    private func drag(_ handle: PadHandle, to point: CGPoint, ended: Bool) {
        let moved = PadLayout.moving(handle, to: point, in: navigator.draft ?? state.settings, surface: surface)
        if ended {
            navigator.draft = nil
            state.settings = moved
        } else {
            navigator.draft = moved
        }
    }

    /// Which line the caption shows; a new one swaps in.
    private var captionKey: String {
        if !state.settings.enabled { return "off" }
        if let hovered, hovered != navigator.selection { return "hover.\(hovered.id)" }
        if let selection = navigator.selection { return selection == .flick || isBottom(selection) ? "strip" : "selected" }
        return "idle"
    }

    /// The strip's two gestures in one sentence: where the flick is, said in the same breath as the taps.
    private var stripSentence: String {
        let flick = ZoneLook.make(.flick, settings: drawn)
        guard flick.active else { return "Tap the strip for its three actions. Flicks are off." }
        return "Tap the strip for its three actions, flick it sideways for \(flick.marks[0].label) and \(flick.marks[1].label)."
    }

    private func isBottom(_ zone: PadZone) -> Bool {
        if case .bottom = zone { return true }
        return false
    }

    @ViewBuilder private var caption: some View {
        if !state.settings.enabled {
            HStack(spacing: Theme.Space.oneAndHalf) {
                Text("Edgewise is off. The trackpad and the keys work as macOS sets them.")
                    .foregroundStyle(.secondary)
                Button("Turn On") { state.settings.enabled = true }
                    .controlSize(.small)
            }
            .font(Theme.Typeface.body)
        } else if let hovered, hovered != navigator.selection {
            let look = ZoneLook.make(hovered, settings: drawn)
            HStack(spacing: Theme.Space.one) {
                Text(hovered.title).foregroundStyle(.primary)
                Text(look.summary).foregroundStyle(look.active ? look.category.tint : .secondary)
            }
            .font(Theme.Typeface.bodyStrong)
        } else if let selection = navigator.selection, selection == .flick || isBottom(selection) {
            Text("\(stripSentence)\nDrag the grips on the trackpad to resize the strip.")
                .font(Theme.Typeface.body)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        } else if navigator.selection != nil {
            Text("Drag the grips on the trackpad to resize the zone.")
                .font(Theme.Typeface.body)
                .foregroundStyle(.tertiary)
        } else {
            Text("Click a zone to change what it does, or touch it on your trackpad.")
                .font(Theme.Typeface.body)
                .foregroundStyle(.secondary)
        }
    }
}

/// What the edges control right now and what plays, laid out under the trackpad where each belongs: the left edge's
/// level under the left edge, the right edge's under the right, what plays under the bottom strip that controls it.
struct LiveStrip: View {
    let state: AppState

    var body: some View {
        let edges = state.settings.edges
        HStack(alignment: .center, spacing: Theme.Space.three) {
            LevelReadoutView(kind: Self.kind(for: edges.left, other: edges.right), levels: state.levels)
                .frame(maxWidth: .infinity, alignment: .leading)
            NowPlayingReadout(item: state.nowPlaying)
                .frame(maxWidth: .infinity)
            LevelReadoutView(kind: Self.kind(for: edges.right, other: edges.left), levels: state.levels, trailing: true)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: 44)
    }

    /// The level shown on a side: the edge's own, or, for an edge that is off, the one the other edge does not show.
    static func kind(for action: EdgeAction, other: EdgeAction) -> EdgeAction {
        if action != .off { return action }
        return other == .volume ? .brightness : .volume
    }
}

private struct LevelReadoutView: View {
    let kind: EdgeAction
    let levels: LevelReadout
    var trailing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Theme.Space.oneAndHalf) {
            if !trailing { badge }
            VStack(alignment: trailing ? .trailing : .leading, spacing: 1) {
                // Digits roll to the new value as the engine moves it.
                Text(value)
                    .font(Theme.Typeface.readout)
                    .contentTransition(.digits(numeric, reduceMotion: reduceMotion))
                    .animation(Motion.level.animation(reduceMotion: reduceMotion), value: value)
                Text(caption)
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if trailing { badge }
        }
        .accessibilityElement(children: .combine)
    }

    private var badge: some View {
        GlyphBadge(symbol: symbol, tint: kind.category.tint, size: 30)
            .animation(Motion.swap.animation(reduceMotion: reduceMotion), value: symbol)
    }

    /// The number shown, so the digits roll the right way.
    private var numeric: Double {
        if kind == .volume { return levels.volume ?? 0 }
        return levels.nits ?? levels.brightness ?? 0
    }

    private var symbol: String {
        if kind == .volume {
            if levels.muted { return "speaker.slash.fill" }
            return "speaker.wave.2.fill"
        }
        return levels.boostOn ? "sun.max.trianglebadge.exclamationmark.fill" : "sun.max.fill"
    }

    private var value: String {
        if kind == .volume {
            if levels.muted { return "Muted" }
            return levels.volume.map(Format.percent) ?? "—"
        }
        if let nits = levels.nits { return "\(Int(nits.rounded())) nits" }
        return levels.brightness.map(Format.percent) ?? "—"
    }

    private var caption: String {
        if kind == .volume { return levels.output ?? "Volume" }
        return levels.boostOn ? "Brightness · XDR boost" : "Brightness"
    }
}

private struct NowPlayingReadout: View {
    let item: NowPlaying?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Theme.Space.oneAndHalf) {
            ZStack {
                artwork
                    .id(item?.artworkID ?? item?.title ?? "")
                    .transition(.opacity)
            }
            // A new song swaps in: the old words drift up and out, the new rise into place.
            ZStack(alignment: .leading) {
                words
                    .id(item.map { "\($0.title)\u{1F}\($0.artist)" } ?? "")
                    .transition(.swap(distance: 6, reduceMotion: reduceMotion))
            }
            .frame(maxWidth: 220, alignment: .leading)
        }
        .animation(Motion.swap.animation(reduceMotion: reduceMotion), value: item?.title)
        .animation(Motion.swap.animation(reduceMotion: reduceMotion), value: item?.isPlaying)
        .accessibilityElement(children: .combine)
    }

    private var words: some View {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.map { $0.title.isEmpty ? "Untitled" : $0.title } ?? "Nothing playing")
                    .font(Theme.Typeface.label)
                    .foregroundStyle(item == nil ? .secondary : .primary)
                    .lineLimit(1)
                Text(detail)
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.interpolate)
            }
    }

    private var detail: String {
        guard let item else { return "Tap the bottom strip to play" }
        let state = item.isPlaying ? "Playing" : "Paused"
        return item.artist.isEmpty ? state : "\(item.artist) · \(state)"
    }

    @ViewBuilder private var artwork: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        if let data = item?.artwork, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: 30, height: 30)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Ground.hairline, lineWidth: 0.5))
        } else {
            GlyphBadge(symbol: "music.note", tint: ActionCategory.media.tint, size: 30)
        }
    }
}

/// The first thing in Edgewise's way, with the one action that fixes it.
struct HealthBanner: View {
    let state: AppState
    let problem: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
        HStack(spacing: Theme.Space.oneAndHalf) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Signal.caution)
            VStack(alignment: .leading, spacing: 1) {
                Text(problem).font(Theme.Typeface.bodyStrong)
                Text(detail).font(Theme.Typeface.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Theme.Space.one)
            fix
        }
        .padding(.horizontal, Theme.Space.two)
        .padding(.vertical, Theme.Space.oneAndHalf)
        .background(shape.fill(Signal.caution.opacity(0.1)))
        .overlay(shape.strokeBorder(Signal.caution.opacity(0.35), lineWidth: 0.5))
        .accessibilityElement(children: .contain)
    }

    private var needsAccessibility: Bool { state.health.touchesAvailable && state.health.trackpad != nil && !state.health.accessibility }

    private var detail: String {
        if needsAccessibility {
            return "Needed to take back the click of a tap, handle the keyboard’s keys and press shortcuts."
        }
        if !state.health.touchesAvailable { return "Edgewise can’t read touches. Restarting it often helps." }
        return "Connect a trackpad. Edgewise picks it up by itself."
    }

    @ViewBuilder private var fix: some View {
        if needsAccessibility {
            Button("Grant Access…") { state.actions?.requestAccessibility() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        } else {
            Button("Restart") { state.actions?.restart() }
                .controlSize(.small)
        }
    }
}
