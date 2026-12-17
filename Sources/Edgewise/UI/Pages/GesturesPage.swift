import EdgewiseCore
import SwiftUI

/// The trackpad as a map: pick a zone to change what it does, drag its boundaries to resize it.
struct GesturesPage: View {
    @Bindable var state: AppState
    @Bindable var navigator: Navigator
    /// The settings while a boundary is being dragged; written to `state` when the drag ends, so a drag saves once.
    @State private var draft: EdgewiseSettings?

    var body: some View {
        let settings = draft ?? state.settings
        SettingsPage(
            title: "Gestures",
            subtitle: "Click a zone to choose what it does. Drag the white handles to resize the zones.",
            maxWidth: 1000
        ) {
            HStack(alignment: .top, spacing: Design.Space.xl) {
                VStack(spacing: Design.Space.m) {
                    TrackpadDrawing(
                        settings: settings, surface: surface, style: .map, selection: navigator.zone,
                        onSelect: { navigator.zone = $0 }, onDrag: drag)
                    Text("\(state.health.trackpad?.name ?? "Trackpad") · \(Format.size(surface))")
                        .font(Design.Typeface.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding(.top, Design.Space.s)
                .frame(maxWidth: .infinity)
                ZoneInspector(state: state, navigator: navigator, surface: surface)
                    .frame(width: Design.Metrics.inspectorWidth)
            }
        }
    }

    private var surface: Surface { state.health.trackpad?.surface ?? .macBookPro14 }

    private func drag(_ handle: PadHandle, to point: CGPoint, ended: Bool) {
        let moved = PadLayout.moving(handle, to: point, in: draft ?? state.settings, surface: surface)
        if ended {
            draft = nil
            state.settings = moved
        } else {
            draft = moved
        }
        if !ended { select(for: handle) }
    }

    /// Dragging a boundary selects the zone it belongs to, so the inspector shows the number being changed.
    private func select(for handle: PadHandle) {
        switch handle {
        case .stripHeight, .middleLeft, .middleRight:
            if case .bottom = navigator.zone {} else { navigator.zone = .bottom(.middle) }
        case .flickZone: navigator.zone = .flick
        case .topBand: navigator.zone = .top
        case .cornerLeft: navigator.zone = .corner(.topLeft)
        case .cornerRight: navigator.zone = .corner(.topRight)
        }
    }
}

/// What the selected zone does, and its sizes.
struct ZoneInspector: View {
    @Bindable var state: AppState
    let navigator: Navigator
    let surface: Surface

    var body: some View {
        let zone = navigator.zone
        let look = ZoneLook.make(zone, settings: state.settings)
        VStack(alignment: .leading, spacing: Design.Space.l) {
            HStack(spacing: Design.Space.m) {
                IconTile(symbol: look.active ? look.symbol : zoneSymbol(zone), tint: look.category.tint, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(zone.title).font(Design.Typeface.panelTitle)
                    Text(explanation(zone))
                        .font(Design.Typeface.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .id(zone)
            .transition(.opacity)
            content(for: zone)
        }
        .animation(Motion.quick, value: zone)
    }

    @ViewBuilder private func content(for zone: PadZone) -> some View {
        switch zone {
        case .bottom(let bottom):
            SettingsGroup(title: "Tap") {
                SettingsRow(title: "Taps in the strip") {
                    Toggle("", isOn: $state.settings.bottom.taps).toggleStyle(.switch).labelsHidden()
                        .controlSize(.small)
                }
                ActionRow(state: state, trigger: bottom.trigger, enabled: state.settings.bottom.taps)
            }
            SettingsGroup(title: "Size", footer: "Shared by the three tap zones. Drag on the drawing, or set it here.") {
                MillimetreRow(
                    title: "Strip height", value: $state.settings.bottom.stripHeight,
                    range: BottomSettings.stripHeightRange, upper: state.settings.bottom.flickZone - PadLayout.minimumGap,
                    length: surface.heightMillimetres)
                MillimetreRow(
                    title: "Middle width", value: $state.settings.bottom.middleWidth,
                    range: BottomSettings.middleWidthRange, length: surface.widthMillimetres)
            }
        case .flick:
            SettingsGroup(title: "Flick") {
                SettingsRow(title: "Flicks along the bottom") {
                    Toggle("", isOn: $state.settings.bottom.flicks).toggleStyle(.switch).labelsHidden()
                        .controlSize(.small)
                }
                ActionRow(state: state, trigger: .bottomFlickLeft, title: "Flick left", enabled: state.settings.bottom.flicks)
                ActionRow(
                    state: state, trigger: .bottomFlickRight, title: "Flick right", enabled: state.settings.bottom.flicks)
            }
            SettingsGroup(title: "Size", footer: "A flick has to start this close to the bottom edge.") {
                MillimetreRow(
                    title: "Starts within", value: $state.settings.bottom.flickZone, range: BottomSettings.flickZoneRange,
                    lower: state.settings.bottom.stripHeight + PadLayout.minimumGap,
                    upper: 1 - state.settings.top.band - PadLayout.minimumEdgeRun, length: surface.heightMillimetres)
            }
        case .top:
            SettingsGroup(title: "Slide along the top", footer: state.settings.top.mode.explanation) {
                SettingsRow(title: "Does") {
                    Picker("", selection: $state.settings.top.mode) {
                        ForEach(TopMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            if state.settings.top.mode == .tabs, !state.health.accessibility {
                AccessibilityNote(state: state, reason: "Switching tabs presses keys, which needs Accessibility.")
            }
            SettingsGroup(title: "Feel") {
                MillimetreRow(
                    title: "Strip height", value: $state.settings.top.band, range: TopSettings.bandRange,
                    upper: 1 - state.settings.bottom.flickZone - PadLayout.minimumEdgeRun,
                    length: surface.heightMillimetres)
                SliderRow(
                    title: "Rest before sliding", value: $state.settings.top.restMilliseconds,
                    range: TopSettings.restRange, step: 25, format: Format.milliseconds)
                SliderRow(
                    title: "Travel per step", value: $state.settings.top.stepMillimetres, range: TopSettings.stepRange,
                    step: 0.5, format: Format.millimetres)
            }
            .disabled(state.settings.top.mode == .off)
        case .corner(let corner):
            SettingsGroup(title: "Double tap") {
                SettingsRow(title: "Corners") {
                    Toggle("", isOn: $state.settings.corners.enabled).toggleStyle(.switch).labelsHidden()
                        .controlSize(.small)
                }
                ActionRow(state: state, trigger: corner.trigger, enabled: state.settings.corners.enabled)
            }
            SettingsGroup(title: "Feel", footer: "Shared by both corners. A single tap there does nothing, so a resting thumb is safe.") {
                SliderRow(
                    title: "Corner size", value: $state.settings.corners.sizeMillimetres,
                    range: CornerSettings.sizeRange, step: 0.5, format: Format.millimetres)
                SliderRow(
                    title: "Second tap within", value: $state.settings.corners.doubleTapMilliseconds,
                    range: CornerSettings.doubleTapRange, step: 25, format: Format.milliseconds)
            }
            .disabled(!state.settings.corners.enabled)
        case .edge(let edge):
            SettingsGroup(title: "Slide up and down") {
                SettingsRow(title: "Controls") {
                    Picker("", selection: edgeBinding(edge)) {
                        ForEach(EdgeAction.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            Button {
                navigator.page = .edges
            } label: {
                Label("Sensitivity, stops and limits", systemImage: "arrow.forward.circle")
            }
            .buttonStyle(.link)
            .padding(.leading, Design.Space.xs)
        }
    }

    private func edgeBinding(_ edge: EdgewiseCore.Edge) -> Binding<EdgeAction> {
        edge == .left ? $state.settings.edges.left : $state.settings.edges.right
    }

    private func zoneSymbol(_ zone: PadZone) -> String {
        switch zone {
        case .edge: "arrow.up.and.down"
        case .bottom: "hand.tap"
        case .flick: "arrow.left.and.right"
        case .top: "macwindow.on.rectangle"
        case .corner: "hand.tap"
        }
    }

    private func explanation(_ zone: PadZone) -> String {
        switch zone {
        case .edge(let edge): "Slide a finger up or down along the \(edge == .left ? "left" : "right") edge."
        case .bottom: "Tap once in the strip along the bottom edge."
        case .flick: "Flick sideways, starting near the bottom edge."
        case .top: "The strip along the top edge."
        case .corner: "Tap twice, quickly, in the corner."
        }
    }
}

/// A trigger's action, with a button to try it.
private struct ActionRow: View {
    let state: AppState
    let trigger: Trigger
    var title = "Action"
    var enabled = true

    var body: some View {
        let action = state.settings.bindings[trigger]
        VStack(alignment: .leading, spacing: Design.Space.s) {
            HStack {
                Text(title).font(Design.Typeface.rowTitle)
                Spacer()
                Button("Try") { state.actions?.perform(action) }
                    .controlSize(.small)
                    .disabled(action == .none || !enabled)
                    .help("Carry out the action now")
            }
            ActionPicker(state: state, trigger: trigger)
            if action.needsAccessibility, !state.health.accessibility {
                Text("Needs Accessibility to press keys.")
                    .font(Design.Typeface.caption)
                    .foregroundStyle(Palette.caution)
            }
        }
        .padding(.horizontal, Design.Space.m)
        .padding(.vertical, Design.Space.m - 2)
        .disabled(!enabled)
    }
}

/// A share of the pad edited in millimetres.
private struct MillimetreRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var lower: Double = -.infinity
    var upper: Double = .infinity
    let length: Double

    var body: some View {
        let low = max(range.lowerBound, min(lower, range.upperBound))
        let high = max(low + 0.0001, min(range.upperBound, upper))
        VStack(alignment: .leading, spacing: Design.Space.xs) {
            HStack {
                Text(title).font(Design.Typeface.rowTitle)
                Spacer()
                Text(Format.millimetres(value * length)).font(Design.Typeface.readout).foregroundStyle(.secondary)
            }
            Slider(
                value: Binding(
                    get: { min(max(value, low), high) },
                    set: { value = (($0 * length / 0.5).rounded() * 0.5) / length }),
                in: low...high
            )
            .controlSize(.small)
        }
        .padding(.horizontal, Design.Space.m)
        .padding(.vertical, Design.Space.m - 2)
    }
}

/// A plain value with a slider under its name.
struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double?
    let format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.xs) {
            HStack {
                Text(title).font(Design.Typeface.rowTitle)
                Spacer()
                Text(format(value)).font(Design.Typeface.readout).foregroundStyle(.secondary)
            }
            Group {
                if let step {
                    Slider(value: $value, in: range, step: step)
                } else {
                    Slider(value: $value, in: range)
                }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, Design.Space.m)
        .padding(.vertical, Design.Space.m - 2)
    }
}

/// Accessibility is missing for something on this page.
struct AccessibilityNote: View {
    let state: AppState
    let reason: String

    var body: some View {
        Banner(kind: .caution, title: "Accessibility is off", message: reason) {
            Button("Grant…") { state.actions?.requestAccessibility() }
                .controlSize(.small)
        }
    }
}
