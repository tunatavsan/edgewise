import EdgewiseCore
import SwiftUI

/// The menu bar panel: on and off, the two levels, what is playing with its three controls, and the way to the window.
struct MenuPanelView: View {
    @Bindable var state: AppState
    /// Asks the panel to close (after a menu row was chosen).
    var dismiss: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, Design.Space.l)
                .padding(.top, Design.Space.l)
                .padding(.bottom, Design.Space.m)
            if let problem = state.health.problem {
                PanelProblem(state: state, problem: problem)
                    .padding(.horizontal, Design.Space.m)
                    .padding(.bottom, Design.Space.m)
            }
            PanelDivider()
            VStack(spacing: Design.Space.m + 2) {
                PanelLevel(
                    title: "Volume", detail: state.levels.output,
                    symbol: state.levels.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", tint: Palette.volume,
                    value: state.levels.muted ? nil : state.levels.volume,
                    readout: state.levels.muted ? "Muted" : state.levels.volume.map(Format.percent) ?? "–")
                PanelLevel(
                    title: "Brightness", detail: nil, symbol: "sun.max.fill", tint: Palette.brightness,
                    value: state.levels.brightness,
                    readout: state.levels.nits.map(Format.nits) ?? state.levels.brightness.map(Format.percent) ?? "–",
                    boosted: state.levels.boostOn)
            }
            .padding(.horizontal, Design.Space.l)
            .padding(.vertical, Design.Space.m + 2)
            PanelDivider()
            VStack(spacing: Design.Space.m) {
                NowPlayingCard(item: state.nowPlaying, style: .panel)
                MediaControls(state: state)
            }
            .padding(.horizontal, Design.Space.l)
            .padding(.vertical, Design.Space.m + 2)
            PanelDivider()
            VStack(spacing: 0) {
                Button {
                    dismiss()
                    state.actions?.openMainWindow()
                } label: {
                    MenuRowLabel(title: "Open Edgewise…", shortcut: "⌘,")
                }
                .keyboardShortcut(",", modifiers: .command)
                Button {
                    state.actions?.quit()
                } label: {
                    MenuRowLabel(title: "Quit Edgewise", shortcut: "⌘Q")
                }
                .keyboardShortcut("q", modifiers: .command)
            }
            .buttonStyle(MenuRowButtonStyle())
            .padding(.horizontal, Design.Space.xs + 2)
            .padding(.vertical, Design.Space.xs + 2)
        }
        .frame(width: Design.Metrics.menuPanelWidth)
    }

    private var header: some View {
        HStack(spacing: Design.Space.m) {
            AppIconView(size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("Edgewise").font(Design.Typeface.panelTitle)
                Text(statusLine)
                    .font(Design.Typeface.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: Design.Space.s)
            Toggle("Edgewise is on", isOn: $state.settings.enabled)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private var statusLine: String {
        guard state.settings.enabled else { return "Paused" }
        guard let pad = state.health.trackpad else { return "Waiting for a trackpad" }
        return "On · \(pad.name)"
    }
}

private struct PanelDivider: View {
    var body: some View {
        Rectangle().fill(Palette.separator).frame(height: 1).padding(.horizontal, Design.Space.l)
    }
}

private struct PanelProblem: View {
    let state: AppState
    let problem: String

    var body: some View {
        HStack(alignment: .top, spacing: Design.Space.s + 2) {
            Image(systemName: StatusKind.caution.symbol)
                .foregroundStyle(StatusKind.caution.tint)
                .font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: Design.Space.s) {
                Text(problem).font(Design.Typeface.captionStrong).fixedSize(horizontal: false, vertical: true)
                if !state.health.accessibility {
                    Button("Grant Access…") { state.actions?.requestAccessibility() }
                        .controlSize(.small)
                } else {
                    Button("Restart") { state.actions?.restart() }
                        .controlSize(.small)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Design.Space.m)
        .background(
            RoundedRectangle(cornerRadius: Design.Radius.group, style: .continuous)
                .fill(StatusKind.caution.tint.opacity(0.12)))
    }
}

/// One live level: its glyph, name, value and bar.
private struct PanelLevel: View {
    let title: String
    let detail: String?
    let symbol: String
    let tint: Color
    let value: Double?
    let readout: String
    var boosted = false

    var body: some View {
        HStack(spacing: Design.Space.m) {
            SymbolDisc(symbol: symbol, tint: tint, size: 28)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: Design.Space.xs + 2) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    if let detail {
                        Text(detail).font(Design.Typeface.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if boosted { Badge(text: "XDR", tint: Palette.brightness) }
                    Spacer(minLength: Design.Space.s)
                    Text(readout).font(Design.Typeface.readout).foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                LevelBar(value: value, tint: tint, boosted: boosted)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) \(readout)")
    }
}

/// Back, play or pause, forward: the bottom strip's default actions as buttons.
private struct MediaControls: View {
    let state: AppState
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        let skip = state.settings.media.skipSeconds
        let playing = state.nowPlaying?.isPlaying == true
        let available = state.nowPlaying != nil
        let row = HStack(spacing: Design.Space.l + 4) {
            control(ActionStyle.symbol(.skipBackward, skipSeconds: skip), size: 38, label: "Skip back") {
                state.actions?.perform(.skipBackward)
            }
            control(playing ? "pause.fill" : "play.fill", size: 48, label: playing ? "Pause" : "Play", prominent: true) {
                state.actions?.perform(.playPause)
            }
            control(ActionStyle.symbol(.skipForward, skipSeconds: skip), size: 38, label: "Skip forward") {
                state.actions?.perform(.skipForward)
            }
        }
        .frame(maxWidth: .infinity)
        .disabled(!available)
        .opacity(available ? 1 : 0.45)
        if isSnapshot {
            row
        } else {
            GlassEffectContainer(spacing: Design.Space.l) { row }
        }
    }

    private func control(
        _ symbol: String, size: CGFloat, label: String, prominent: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: prominent ? 19 : 15, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(prominent ? AnyShapeStyle(Palette.media) : AnyShapeStyle(.primary))
        .edgewiseGlass(in: Circle(), tint: prominent ? Palette.media : nil, interactive: true)
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct MenuRowLabel: View {
    let title: String
    let shortcut: String

    var body: some View {
        HStack {
            Text(title).font(Design.Typeface.rowTitle)
            Spacer()
            Text(shortcut).font(Design.Typeface.rowTitle).foregroundStyle(.tertiary)
        }
    }
}
