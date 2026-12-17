import EdgewiseCore
import SwiftUI

/// Gestures mode: the trackpad, large, with its zones engraved; click a zone (or touch it on the real trackpad) and
/// the inspector slides in beside it. Under the trackpad, a quiet line of what Edgewise controls right now.
struct GesturesScene: View {
    @Bindable var state: AppState
    @Bindable var navigator: Navigator
    @State private var hovered: PadZone?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let inspectorSpace = navigator.selection == nil ? 0 : Theme.Metrics.inspectorWidth + Theme.Space.two
            let column = CGSize(width: proxy.size.width - inspectorSpace, height: proxy.size.height)
            HStack(spacing: 0) {
                padColumn(column)
                    .frame(width: column.width, height: column.height)
                if let zone = navigator.selection {
                    ZoneInspector(state: state, navigator: navigator, zone: zone)
                        .frame(width: Theme.Metrics.inspectorWidth)
                        .padding(.vertical, Theme.Space.two)
                        .padding(.trailing, Theme.Space.two)
                        .transition(
                            reduceMotion
                                ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .background(StudioBackground(focus: UnitPoint(x: navigator.selection == nil ? 0.5 : 0.36, y: 0.42)))
        .animation(Motion.adaptive(Motion.select, reduceMotion: reduceMotion), value: navigator.selection == nil)
        .onExitCommand {
            // Escape steps back: out of the action grid first, then out of the zone.
            if navigator.choosing != nil { navigator.choosing = nil } else { navigator.selection = nil }
        }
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
            caption
                .frame(width: width, height: 56)
            Spacer(minLength: Theme.Space.two)
            if let problem = state.health.problem {
                HealthBanner(state: state, problem: problem)
                    .frame(width: width)
                    .padding(.bottom, Theme.Space.two)
            }
            LiveStrip(state: state)
                .frame(width: width)
                .padding(.bottom, Theme.Space.three)
        }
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

    var body: some View {
        HStack(spacing: Theme.Space.oneAndHalf) {
            if !trailing { badge }
            VStack(alignment: trailing ? .trailing : .leading, spacing: 1) {
                Text(value)
                    .font(Theme.Typeface.readout)
                    .contentTransition(.numericText())
                    .animation(Motion.level, value: value)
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

    var body: some View {
        HStack(spacing: Theme.Space.oneAndHalf) {
            artwork
            VStack(alignment: .leading, spacing: 1) {
                Text(item.map { $0.title.isEmpty ? "Untitled" : $0.title } ?? "Nothing playing")
                    .font(Theme.Typeface.label)
                    .foregroundStyle(item == nil ? .secondary : .primary)
                    .lineLimit(1)
                Text(detail)
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: 220, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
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
