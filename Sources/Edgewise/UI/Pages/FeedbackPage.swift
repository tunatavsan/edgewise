import EdgewiseCore
import SwiftUI

/// What the user feels and sees: trackpad haptics and the HUD.
struct FeedbackPage: View {
    @Bindable var state: AppState

    var body: some View {
        SettingsPage(title: "Feedback & HUD", subtitle: "Ticks you feel on the trackpad, and the levels you see on screen.") {
            SettingsGroup(title: "Haptics") {
                SettingsRow(title: "Haptic feedback", detail: "Ticks on the trackpad as levels pass stops and gestures land.") {
                    Toggle("", isOn: $state.settings.feedback.haptics).toggleStyle(.switch).labelsHidden()
                }
                Group {
                    SettingsRow(title: "Strength") {
                        Picker("", selection: $state.settings.feedback.strength) {
                            ForEach(HapticStrength.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    SettingsRow(title: "Feel it", detail: "Plays each cue at this strength.") {
                        HStack(spacing: Design.Space.xs + 2) {
                            tryButton("Tick", .tick)
                            tryButton("Stop", .detent)
                            tryButton("Limit", .limit)
                            tryButton("Action", .confirm)
                        }
                    }
                    SettingsRow(title: "Tick every", detail: "While a level moves. The ends always tick.") {
                        Picker("", selection: $state.settings.feedback.detentPercent) {
                            Text("Off").tag(0)
                            ForEach(detentChoices, id: \.self) { Text("\($0) %").tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    SettingsRow(title: "Tick when a slide starts") {
                        Toggle("", isOn: $state.settings.feedback.tickOnStart).toggleStyle(.switch).labelsHidden()
                    }
                }
                .disabled(!state.settings.feedback.haptics)
            }

            SettingsGroup(title: "HUD") {
                SettingsRow(title: "Show the HUD", detail: "Edgewise's own level display, made of Liquid Glass.") {
                    HStack(spacing: Design.Space.s) {
                        Button("Preview") { preview() }
                            .controlSize(.small)
                            .disabled(!state.settings.appearance.showHUD)
                        Toggle("", isOn: $state.settings.appearance.showHUD).toggleStyle(.switch).labelsHidden()
                    }
                }
                Group {
                    GroupContent {
                        VStack(alignment: .leading, spacing: Design.Space.s) {
                            Text("Position").font(Design.Typeface.rowTitle)
                            HStack(spacing: Design.Space.m) {
                                ForEach(HUDPosition.allCases, id: \.self) { position in
                                    OptionCard(
                                        title: position.title, isSelected: state.settings.appearance.position == position,
                                        action: {
                                            state.settings.appearance.position = position
                                            preview()
                                        }
                                    ) { PositionArt(position: position) }
                                }
                            }
                        }
                    }
                    GroupContent {
                        VStack(alignment: .leading, spacing: Design.Space.s) {
                            Text("Glass").font(Design.Typeface.rowTitle)
                            HStack(spacing: Design.Space.m) {
                                ForEach(GlassLook.allCases, id: \.self) { look in
                                    OptionCard(
                                        title: look.title, subtitle: look.explanation,
                                        isSelected: state.settings.appearance.glass == look,
                                        action: {
                                            state.settings.appearance.glass = look
                                            preview()
                                        }
                                    ) { GlassArt(look: look) }
                                }
                            }
                        }
                    }
                    SettingsRow(title: "Hide after", detail: "Once the finger lifts.") {
                        ValueSlider(value: $state.settings.appearance.hideDelay, range: 0.4...3, step: 0.1, format: Format.seconds)
                    }
                    SettingsRow(title: "Show on touch", detail: "Show the level as soon as a finger rests on an edge.") {
                        Toggle("", isOn: $state.settings.appearance.showOnTouch).toggleStyle(.switch).labelsHidden()
                    }
                }
                .disabled(!state.settings.appearance.showHUD)
            }
        }
    }

    private var detentChoices: [Int] {
        let base = [5, 10, 25]
        let current = state.settings.feedback.detentPercent
        return current == 0 || base.contains(current) ? base : (base + [current]).sorted()
    }

    private func tryButton(_ title: String, _ haptic: Haptic) -> some View {
        Button(title) { state.actions?.playHaptic(haptic) }
            .controlSize(.small)
    }

    /// A sample level on the right edge's control, so the look can be judged where it appears.
    private func preview() {
        let action = state.settings.edges.right == .off ? EdgeAction.volume : state.settings.edges.right
        let level = action == .volume ? (state.levels.volume ?? 0.6) : (state.levels.brightness ?? 0.6)
        state.actions?.previewHUD(.level(LevelHUD(action: action, level: level, nits: action == .brightness ? state.levels.nits : nil)))
    }
}

/// A small screen with the HUD where the setting puts it.
private struct PositionArt: View {
    let position: HUDPosition

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                Wallpaper()
                // The Dock.
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(.white.opacity(0.35))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.white.opacity(0.5), lineWidth: 0.5))
                    .frame(width: size.width * 0.5, height: 9)
                    .position(x: size.width / 2, y: size.height - 8)
                // The HUD.
                Capsule()
                    .fill(.white.opacity(0.75))
                    .overlay(
                        HStack(spacing: 3) {
                            Image(systemName: "speaker.wave.2.fill").font(.system(size: 6, weight: .bold))
                            Capsule().fill(.black.opacity(0.15)).frame(height: 3)
                                .overlay(alignment: .leading) { Capsule().fill(.black.opacity(0.55)).frame(width: 14, height: 3) }
                        }
                        .foregroundStyle(.black.opacity(0.6))
                        .padding(.horizontal, 5)
                    )
                    .frame(width: 50, height: 12)
                    .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
                    .position(x: size.width / 2, y: position == .centre ? size.height / 2 : size.height - 24)
            }
        }
    }
}

/// The three glass looks over the same picture.
private struct GlassArt: View {
    let look: GlassLook

    var body: some View {
        ZStack {
            Wallpaper()
            switch look {
            case .dock:
                Capsule()
                    .fill(LinearGradient(colors: [.white.opacity(0.6), .white.opacity(0.28)], startPoint: .top, endPoint: .bottom))
                    .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white, .white.opacity(0.2)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5))
                    .frame(width: 64, height: 22)
                    .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
            case .lens:
                Capsule()
                    .fill(.white.opacity(0.06))
                    .overlay(Capsule().strokeBorder(
                        AngularGradient(colors: [.white.opacity(0.9), .white.opacity(0.1), .white.opacity(0.7), .white.opacity(0.1), .white.opacity(0.9)], center: .center),
                        lineWidth: 2.5))
                    .frame(width: 64, height: 22)
                    .scaleEffect(1.04)
            case .clear:
                Capsule()
                    .fill(.white.opacity(0.22))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 0.75))
                    .frame(width: 64, height: 22)
            }
        }
    }
}

/// A calm desktop picture for the option cards.
private struct Wallpaper: View {
    var body: some View {
        LinearGradient(
            colors: [Color(nsColor: NSColor(hex: 0x3A6FD8)), Color(nsColor: NSColor(hex: 0x8E5BD8)), Color(nsColor: NSColor(hex: 0xE0729B))],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
        .overlay(
            RadialGradient(colors: [.white.opacity(0.25), .clear], center: UnitPoint(x: 0.3, y: 0.2), startRadius: 0, endRadius: 80)
        )
    }
}
