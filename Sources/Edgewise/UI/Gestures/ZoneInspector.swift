import EdgewiseCore
import SwiftUI

/// Everything about one zone, beside the trackpad: what the gesture is, what it does, how it feels and how big it
/// is, and a button to try it. A glass panel over the canvas. Moving to another zone swaps the page in place
/// (`Motion.swap`); the action grid pushes in from the side (`Motion.push`).
struct ZoneInspector: View {
    @Bindable var state: AppState
    @Bindable var navigator: Navigator
    let zone: PadZone
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionFrame) private var motionFrame

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
        ZStack(alignment: .top) {
            if let motionFrame, case .zoneChanges(let from) = motionFrame.scene {
                // A filmstrip frame: both pages where the swap has them at that moment.
                let away = motionFrame.progress(Motion.swap)
                ZonePage(state: state, navigator: navigator, zone: from)
                    .modifier(SwapEffect(role: .leaving, away: away, distance: Self.swapDistance))
                ZonePage(state: state, navigator: navigator, zone: zone)
                    .modifier(SwapEffect(role: .arriving, away: 1 - away, distance: Self.swapDistance))
            } else {
                ZonePage(state: state, navigator: navigator, zone: zone)
                    .id(zone)
                    .transition(.swap(distance: Self.swapDistance, reduceMotion: reduceMotion))
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .edgewiseGlass(in: shape)
        .clipShape(shape)
        .animation(Motion.swap.animation(reduceMotion: reduceMotion), value: zone)
    }

    private static let swapDistance: CGFloat = 10
}

/// One zone's page in the inspector.
private struct ZonePage: View {
    @Bindable var state: AppState
    @Bindable var navigator: Navigator
    let zone: PadZone
    @State private var editingSize = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ZStack(alignment: .top) {
                if let trigger = navigator.choosing {
                    ActionGrid(state: state, trigger: trigger, title: title(of: trigger)) {
                        navigator.choosing = nil
                    }
                    .transition(.push(from: .trailing, reduceMotion: reduceMotion))
                } else {
                    VStack(spacing: 0) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: Theme.Space.three) {
                                GestureIllustration(zone: zone, settings: drawn, surface: surface)
                                    .frame(height: 124)
                                    .frame(maxWidth: .infinity)
                                    .well(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                                actionSection
                                feelSection
                                sizeSection
                            }
                            .padding(.horizontal, Theme.Space.two)
                            .padding(.bottom, Theme.Space.two)
                        }
                        .scrollIndicators(.automatic)
                        footer
                    }
                    .transition(.push(from: .leading, reduceMotion: reduceMotion))
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .clipped()
        }
        .animation(Motion.push.animation(reduceMotion: reduceMotion), value: navigator.choosing)
    }

    private var surface: Surface { state.health.trackpad?.surface ?? Theme.Metrics.fallbackSurface }
    private var drawn: EdgewiseSettings { navigator.draft ?? state.settings }
    private var look: ZoneLook { ZoneLook.make(zone, settings: drawn) }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: Theme.Space.oneAndHalf) {
            GlyphBadge(
                symbol: look.marks.count == 1 ? look.marks[0].symbol : "arrow.left.and.right",
                tint: look.active ? look.category.tint : ActionCategory.none.tint, size: 38,
                appIcon: look.appBundleID.flatMap { AppLookup.icon(for: $0) })
            VStack(alignment: .leading, spacing: 2) {
                Text(zone.title).font(Theme.Typeface.title)
                Text(zone.gesture).font(Theme.Typeface.caption).foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Theme.Space.one)
            Button {
                navigator.selection = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Ground.raised))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(Theme.Space.two)
    }

    // MARK: Action

    @ViewBuilder private var actionSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.one) {
            switch zone {
            case .edge(let edge):
                GroupLabel("Sliding controls")
                HStack(spacing: Theme.Space.one) {
                    ForEach(EdgeAction.allCases, id: \.self) { action in
                        ChoiceTile(
                            symbol: action.symbol, title: action.title, tint: action.category.tint,
                            selected: state.settings.edges.action(for: edge) == action
                        ) {
                            if edge == .left { state.settings.edges.left = action } else { state.settings.edges.right = action }
                        }
                    }
                }
            case .top:
                GroupLabel("Sliding steps through")
                HStack(spacing: Theme.Space.one) {
                    ForEach(TopMode.allCases, id: \.self) { mode in
                        ChoiceTile(
                            symbol: mode.symbol, title: mode.title,
                            tint: mode == .off ? ActionCategory.none.tint : ActionCategory.switching.tint,
                            selected: state.settings.top.mode == mode
                        ) { state.settings.top.mode = mode }
                    }
                }
                Text(state.settings.top.mode.explanation)
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if state.settings.top.mode == .windowPlacement {
                    Text(
                        "The finger can go anywhere on the pad once it is ready. The window glides to its place; "
                            + "a filled window shrinks to the middle at its earlier size, its proportions kept.")
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if [.tabs, .windowPlacement].contains(state.settings.top.mode) { accessibilityNote }
            case .bottom(let bottom):
                GroupLabel("Action")
                ActionRow(state: state, trigger: bottom.trigger, label: nil) { navigator.choosing = bottom.trigger }
                    .disabled(!state.settings.bottom.taps)
                SwitchRow(title: "Taps in the bottom strip", detail: "All three zones", isOn: $state.settings.bottom.taps)
                    .padding(.top, Theme.Space.half)
                needsAccessibilityNote(for: [bottom.trigger])
                // The strip's other gesture lives in the same place: say so, one click away.
                GroupLabel("Also in this strip").padding(.top, Theme.Space.oneAndHalf)
                let flick = ZoneLook.make(.flick, settings: drawn)
                SiblingRow(
                    symbol: "arrow.left.and.right", title: "Flick sideways", detail: flick.summary,
                    tint: flick.active ? flick.category.tint : ActionCategory.none.tint
                ) { navigator.selection = .flick }
            case .flick:
                GroupLabel("Actions")
                ActionRow(state: state, trigger: .bottomFlickLeft, label: "Flick left") {
                    navigator.choosing = .bottomFlickLeft
                }
                .disabled(!state.settings.bottom.flicks)
                ActionRow(state: state, trigger: .bottomFlickRight, label: "Flick right") {
                    navigator.choosing = .bottomFlickRight
                }
                .disabled(!state.settings.bottom.flicks)
                SwitchRow(
                    title: "Flicks in the bottom strip", detail: "A flick moves sideways; a tap stays put.",
                    isOn: $state.settings.bottom.flicks
                )
                .padding(.top, Theme.Space.half)
                needsAccessibilityNote(for: [.bottomFlickLeft, .bottomFlickRight])
                GroupLabel("Also in this strip").padding(.top, Theme.Space.oneAndHalf)
                SiblingRow(
                    symbol: "hand.tap", title: "Tap once",
                    detail: BottomZone.allCases.map { ZoneLook.make(.bottom($0), settings: drawn).marks[0].label }
                        .joined(separator: " · "),
                    tint: tapTint
                ) { navigator.selection = .bottom(.middle) }
            case .corner(let corner):
                GroupLabel("Action")
                ActionRow(state: state, trigger: corner.trigger, label: nil) { navigator.choosing = corner.trigger }
                    .disabled(!state.settings.corners.enabled)
                SwitchRow(title: "Corner double-taps", detail: "Both corners", isOn: $state.settings.corners.enabled)
                    .padding(.top, Theme.Space.half)
                needsAccessibilityNote(for: [corner.trigger])
            }
        }
    }

    /// The taps' hue: the first third that does something.
    private var tapTint: Color {
        let looks = BottomZone.allCases.map { ZoneLook.make(.bottom($0), settings: drawn) }
        return looks.first(where: \.active)?.category.tint ?? ActionCategory.none.tint
    }

    @ViewBuilder private func needsAccessibilityNote(for triggers: [Trigger]) -> some View {
        if triggers.contains(where: { state.settings.bindings[$0].needsAccessibility }) { accessibilityNote }
    }

    @ViewBuilder private var accessibilityNote: some View {
        if !state.health.accessibility {
            HStack(spacing: Theme.Space.one) {
                Image(systemName: "lock.fill").foregroundStyle(Signal.caution)
                Text("Needs Accessibility.").foregroundStyle(.secondary)
                Button("Grant Access…") { state.actions?.requestAccessibility() }
                    .buttonStyle(.link)
            }
            .font(Theme.Typeface.caption)
        }
    }

    // MARK: Feel

    @ViewBuilder private var feelSection: some View {
        switch zone {
        case .edge(let edge):
            VStack(alignment: .leading, spacing: Theme.Space.oneAndHalf) {
                GroupLabel("Feel · both edges")
                SliderRow(
                    title: "Sensitivity", value: $state.settings.edges.sensitivity, range: 0.5...2, step: 0.1
                ) { $0.formatted(.number.precision(.fractionLength(1))) + "×" }
                SwitchRow(title: "Slide down to raise", isOn: $state.settings.edges.inverted)
                if state.settings.edges.action(for: edge) == .brightness {
                    SwitchRow(
                        title: "Brighter than maximum", detail: "Pull past the top for the XDR range.",
                        isOn: $state.settings.brightnessBoost)
                }
                Button("More in Settings") { navigator.show(.settings, section: .edges) }
                    .buttonStyle(.link)
                    .font(Theme.Typeface.caption)
            }
        case .top:
            VStack(alignment: .leading, spacing: Theme.Space.oneAndHalf) {
                GroupLabel("Feel")
                SliderRow(
                    title: "Rest before sliding", value: $state.settings.top.restMilliseconds,
                    range: TopSettings.restRange, step: 10, format: Format.milliseconds)
                // Window placement is chosen by direction, not in steps.
                if state.settings.top.mode != .windowPlacement {
                    SliderRow(
                        title: "Travel per step", value: $state.settings.top.stepMillimetres,
                        range: TopSettings.stepRange, step: 0.5, format: Format.millimetres)
                }
            }
            .disabled(state.settings.top.mode == .off)
        case .corner:
            VStack(alignment: .leading, spacing: Theme.Space.oneAndHalf) {
                GroupLabel("Feel · both corners")
                SliderRow(
                    title: "Second tap within", value: $state.settings.corners.doubleTapMilliseconds,
                    range: CornerSettings.doubleTapRange, step: 10, format: Format.milliseconds)
            }
            .disabled(!state.settings.corners.enabled)
        case .bottom, .flick:
            EmptyView()
        }
    }

    // MARK: Size

    private var sizeSection: some View {
        // The middle zone has two grips for one measure.
        var seen = Set<String>()
        let handles = zone.handles.filter { seen.insert(PadLayout.label(of: $0)).inserted }
        return VStack(alignment: .leading, spacing: Theme.Space.oneAndHalf) {
            GroupLabel(sizeTitle)
            ForEach(handles, id: \.self) { handle in
                SliderRow(
                    title: PadLayout.label(of: handle), value: sizeBinding(handle),
                    range: PadLayout.range(of: handle, surface: surface), step: PadLayout.snapMillimetres,
                    format: Format.millimetres
                ) { editing in
                    editingSize = editing
                    if !editing { commitDraft() }
                }
            }
        }
    }

    private var sizeTitle: String {
        switch zone {
        case .edge: "Size · both edges"
        case .bottom, .flick: "Size · the whole strip"
        case .corner: "Size · both corners"
        default: "Size"
        }
    }

    private func sizeBinding(_ handle: PadHandle) -> Binding<Double> {
        Binding(
            get: { PadLayout.millimetres(of: handle, in: drawn, surface: surface) },
            set: { value in
                let moved = PadLayout.setting(handle, to: value, in: drawn, surface: surface)
                if editingSize {
                    navigator.draft = moved
                } else {
                    // A step from the keyboard or an assistive device: no drag to wait for.
                    navigator.draft = nil
                    state.settings = moved
                }
            })
    }

    private func commitDraft() {
        guard let draft = navigator.draft else { return }
        navigator.draft = nil
        state.settings = draft
    }

    // MARK: Try

    @ViewBuilder private var footer: some View {
        let tint = look.active ? look.category.tint : ActionCategory.none.tint
        Group {
            switch zone {
            case .edge(let edge):
                let action = state.settings.edges.action(for: edge)
                tryButton("Show the Level", symbol: "eye", tint: tint) { previewLevel(action) }
                    .disabled(action == .off || !state.settings.appearance.showHUD)
            case .bottom(let bottom):
                tryTrigger(bottom.trigger, tint: tint)
            case .corner(let corner):
                tryTrigger(corner.trigger, tint: tint)
            case .flick:
                HStack(spacing: Theme.Space.one) {
                    tryTrigger(.bottomFlickLeft, tint: tint, title: "Try Left")
                    tryTrigger(.bottomFlickRight, tint: tint, title: "Try Right")
                }
            case .top:
                EmptyView()
            }
        }
        .padding(Theme.Space.two)
    }

    private func tryTrigger(_ trigger: Trigger, tint: Color, title: String = "Try") -> some View {
        let action = state.settings.bindings[trigger]
        return tryButton(title, symbol: "play.fill", tint: tint) { state.actions?.perform(action) }
            .disabled(action == .none || !state.settings.enabled)
    }

    private func tryButton(_ title: String, symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(Theme.Typeface.bodyStrong)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(tint)
        .controlSize(.large)
    }

    private func previewLevel(_ action: EdgeAction) {
        let level = action == .volume ? (state.levels.volume ?? 0.5) : (state.levels.brightness ?? 0.5)
        state.actions?.previewHUD(
            .level(
                LevelHUD(
                    action: action, level: level, muted: action == .volume && state.levels.muted, phase: .peek,
                    nits: action == .brightness ? state.levels.nits : nil)))
    }

    private func title(of trigger: Trigger) -> String {
        switch trigger {
        case .bottomFlickLeft: "Flick left"
        case .bottomFlickRight: "Flick right"
        default: zone.title
        }
    }
}

/// The strip's other gesture, as a row that selects it.
private struct SiblingRow: View {
    let symbol: String
    let title: String
    let detail: String
    let tint: Color
    let open: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
        Button(action: open) {
            HStack(spacing: Theme.Space.oneAndHalf) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(Theme.Typeface.label)
                    Text(detail).font(Theme.Typeface.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: Theme.Space.one)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, Theme.Space.oneAndHalf)
            .padding(.vertical, 10)
            .well(in: shape, hover: hovering)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.hover.animation(reduceMotion: reduceMotion), value: hovering)
        .accessibilityLabel("\(title): \(detail)")
        .accessibilityHint("Shows it in the inspector")
    }
}

/// The action a trigger does, as one row that opens the action grid.
private struct ActionRow: View {
    let state: AppState
    let trigger: Trigger
    let label: String?
    let open: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let action = state.settings.bindings[trigger]
        let skip = state.settings.media.skipSeconds
        let category = ActionStyle.category(action)
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
        Button(action: open) {
            HStack(spacing: Theme.Space.oneAndHalf) {
                GlyphBadge(
                    symbol: ActionStyle.symbol(action, skipSeconds: skip), tint: category.tint, size: 32,
                    appIcon: ActionStyle.appIcon(action))
                VStack(alignment: .leading, spacing: 1) {
                    if let label {
                        Text(label).font(Theme.Typeface.caption).foregroundStyle(.secondary)
                    }
                    Text(ActionStyle.title(action, skipSeconds: skip))
                        .font(Theme.Typeface.bodyStrong)
                        .lineLimit(1)
                    if label == nil {
                        Text(category == .none ? "Does nothing" : category.title)
                            .font(Theme.Typeface.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: Theme.Space.one)
                HStack(spacing: 3) {
                    Text("Change")
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                }
                .font(Theme.Typeface.caption)
                .foregroundStyle(.secondary)
            }
            .padding(Theme.Space.oneAndHalf)
            .well(in: shape, hover: hovering && isEnabled)
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.hover.animation(reduceMotion: reduceMotion), value: hovering)
        .accessibilityLabel("\(label ?? trigger.title): \(ActionStyle.title(action, skipSeconds: skip))")
        .accessibilityHint("Opens the list of actions")
    }
}
