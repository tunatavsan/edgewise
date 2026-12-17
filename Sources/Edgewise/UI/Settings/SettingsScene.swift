import AppKit
import EdgewiseCore
import SwiftUI

/// Settings mode: one native grouped form, centred, for everything that is not a zone. Zones (their actions, sizes
/// and timing) live in the Gestures inspector; the gesture thresholds are tuned by calibration.
struct SettingsScene: View {
    @Bindable var state: AppState
    @Bindable var navigator: Navigator
    @State private var confirmingReset = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let margin = max(Theme.Space.four, (proxy.size.width - Theme.Metrics.settingsWidth) / 2)
            ScrollViewReader { reader in
                Form {
                    general.id(SettingsSection.general)
                    feedback.id(SettingsSection.feedback)
                    display.id(SettingsSection.display)
                    keys.id(SettingsSection.keys)
                    edges.id(SettingsSection.edges)
                    media.id(SettingsSection.media)
                    advanced.id(SettingsSection.advanced)
                    about.id(SettingsSection.about)
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .contentMargins(.horizontal, margin, for: .scrollContent)
                .contentMargins(.vertical, Theme.Space.three, for: .scrollContent)
                .onAppear { jump(reader, animated: false) }
                .onChange(of: navigator.settingsSection) { jump(reader, animated: true) }
            }
        }
        .background(StudioBackground(focus: UnitPoint(x: 0.5, y: 0.2)))
    }

    private func jump(_ reader: ScrollViewProxy, animated: Bool) {
        guard let section = navigator.settingsSection else { return }
        if animated {
            // The scroll shows where the section is; under Reduce Motion it simply goes there.
            withAnimation(reduceMotion ? nil : Motion.panel.animation) { reader.scrollTo(section, anchor: .top) }
        } else {
            reader.scrollTo(section, anchor: .top)
        }
    }

    // MARK: General

    private var general: some View {
        Section {
            Toggle(isOn: $state.settings.enabled) {
                Text("Edgewise is on")
                Text("Off leaves the trackpad and the keys to macOS.")
            }
            Toggle(
                "Open at login",
                isOn: Binding(get: { state.launchAtLogin }, set: { state.actions?.setLaunchAtLogin($0) }))
            LabeledContent {
                HStack(spacing: Theme.Space.oneAndHalf) {
                    StatusText(
                        kind: state.health.accessibility ? .good : .caution,
                        text: state.health.accessibility ? "Granted" : "Not granted")
                    if state.health.accessibility {
                        Button("Open Privacy Settings") { state.actions?.openAccessibilitySettings() }
                    } else {
                        Button("Grant Access…") { state.actions?.requestAccessibility() }
                    }
                }
            } label: {
                Text("Accessibility")
                Text("Takes back the click of a bottom-strip tap, handles the keyboard’s keys, presses shortcuts.")
            }
        } header: {
            Text("General")
        }
    }

    // MARK: Feedback

    private var feedback: some View {
        Section {
            Toggle(isOn: $state.settings.feedback.haptics) {
                Text("Haptic feedback")
                Text("Ticks on the trackpad as levels pass their stops and gestures land.")
            }
            Group {
                Picker("Strength", selection: $state.settings.feedback.strength) {
                    ForEach(HapticStrength.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Feel each cue") {
                    HStack(spacing: Theme.Space.half) {
                        feel("Tick", .tick)
                        feel("Stop", .detent)
                        feel("Limit", .limit)
                        feel("Action", .confirm)
                    }
                }
                Picker(selection: $state.settings.feedback.detentPercent) {
                    Text("Off").tag(0)
                    ForEach(Self.choices([5, 10, 25], keeping: state.settings.feedback.detentPercent), id: \.self) {
                        Text("\($0) %").tag($0)
                    }
                } label: {
                    Text("Tick every")
                    Text("While a level moves. Its ends always tick.")
                }
                Toggle("Tick when a slide starts", isOn: $state.settings.feedback.tickOnStart)
            }
            .disabled(!state.settings.feedback.haptics)
        } header: {
            Text("Feedback")
        }
    }

    private func feel(_ title: String, _ haptic: Haptic) -> some View {
        Button(title) { state.actions?.playHaptic(haptic) }
            .controlSize(.small)
    }

    // MARK: Display

    private var display: some View {
        Section {
            LabeledContent {
                HStack(spacing: Theme.Space.oneAndHalf) {
                    Button("Preview") { previewHUD() }
                        .controlSize(.small)
                        .disabled(!state.settings.appearance.showHUD)
                    Toggle("Show the HUD", isOn: $state.settings.appearance.showHUD)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            } label: {
                Text("Show the HUD")
                Text("One island above the Dock for levels, the song, window places, switchers and notices, in dark Liquid Glass. Preview plays them all.")
            }
            Group {
                Picker(selection: $state.settings.appearance.glass) {
                    ForEach(GlassLook.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    Text("Glass")
                    Text(Self.glassNote(state.settings.appearance.glass))
                }
                .pickerStyle(.segmented)
                LabeledContent("Hide after") {
                    ValueSlider(value: $state.settings.appearance.hideDelay, range: 0.4...3, step: 0.1, format: Format.seconds)
                }
                Toggle(isOn: $state.settings.appearance.showOnTouch) {
                    Text("Show on touch")
                    Text("Shows the level as soon as a finger rests on an edge.")
                }
            }
            .disabled(!state.settings.appearance.showHUD)
        } header: {
            Text("Display")
        }
    }

    /// What each look of the island's glass does, under the picker.
    private static func glassNote(_ look: GlassLook) -> String {
        switch look {
        case .dock: "The system’s glass, lightly darkened: what is behind shows through as colour and shape."
        case .lens: "A darker tint over the same glass, for bright or busy backgrounds."
        case .clear: "The lightest tint: the most of what is behind shows through."
        }
    }

    /// Every part of the HUD in one short sequence on screen, with invented data (`HUDPreview`).
    private func previewHUD() {
        let actions = state.actions
        HUDPreview.play { actions?.previewHUD($0) }
    }

    // MARK: Keys

    private var keys: some View {
        Section {
            Toggle(isOn: $state.settings.keys.handleMediaKeys) {
                Text("Handle volume and brightness keys")
                Text("Shows Edgewise’s levels instead of the system’s, with the same stops and limits.")
            }
            Picker(selection: $state.settings.keys.stepPercent) {
                ForEach(Self.choices([2, 5, 10, 20], keeping: state.settings.keys.stepPercent), id: \.self) {
                    Text("\($0) %").tag($0)
                }
            } label: {
                Text("Each press moves")
                Text("With ⌥⇧, a fifth of that.")
            }
            .disabled(!state.settings.keys.handleMediaKeys)
        } header: {
            Text("Keys")
        } footer: {
            if state.settings.keys.handleMediaKeys, !state.health.accessibility {
                Text("The keys need Accessibility. Until it is granted, macOS handles them.")
                    .foregroundStyle(Signal.caution)
            }
        }
    }

    // MARK: Edges

    private var edges: some View {
        Section {
            Picker("Left edge", selection: $state.settings.edges.left) {
                ForEach(EdgeAction.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Right edge", selection: $state.settings.edges.right) {
                ForEach(EdgeAction.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            LabeledContent {
                ValueSlider(value: $state.settings.edges.sensitivity, range: 0.5...2, step: 0.1) {
                    $0.formatted(.number.precision(.fractionLength(1))) + "×"
                }
            } label: {
                Text("Sensitivity")
                Text("How much one slide along the whole edge changes.")
            }
            Toggle("Slide down to raise", isOn: $state.settings.edges.inverted)
            Toggle(isOn: $state.settings.feel.magnets) {
                Text("Brightness stops")
                Text("A slow slide settles on each stop with a tick; a quick one passes through.")
            }
            LabeledContent("Stops") {
                StopsField(stops: $state.settings.feel.brightnessDetents, range: 5...1000, step: 10, unit: "nits")
            }
            .disabled(!state.settings.feel.magnets)
            LabeledContent {
                ValueSlider(value: $state.settings.minimumBrightness, range: 0...0.15, step: 0.01, format: Format.percent)
            } label: {
                Text("Lowest brightness")
                Text("The panel goes black below about 2 %.")
            }
            Toggle(isOn: $state.settings.brightnessBoost) {
                Text("Brighter than maximum")
                Text("Pull past the top of the left edge for the XDR range, up to the panel’s peak.")
            }
            Group {
                LabeledContent("Boost stops") {
                    StopsField(stops: $state.settings.feel.boostDetents, range: 500...1590, step: 50, unit: "nits")
                }
                Picker("Turn the boost off on battery below", selection: $state.settings.feel.boostMinimumBattery) {
                    Text("Never").tag(0)
                    ForEach(Self.choices([10, 20, 30, 40, 50], keeping: state.settings.feel.boostMinimumBattery), id: \.self) {
                        Text("\($0) %").tag($0)
                    }
                }
            }
            .disabled(!state.settings.brightnessBoost)
            LabeledContent {
                ValueSlider(
                    value: Binding(
                        get: { Double(state.settings.feel.headphoneLimit) },
                        set: { state.settings.feel.headphoneLimit = Int($0) }),
                    range: 0...100, step: 5
                ) { $0 == 0 ? "Off" : "\(Int($0)) %" }
            } label: {
                Text("Headphone limit")
                Text("With headphones, a slide or key that starts below this stops at it.")
            }
        } header: {
            Text("Edges")
        } footer: {
            Text("Each edge’s width is set on the trackpad in Gestures.")
        }
    }

    // MARK: Media

    private var media: some View {
        Section {
            Picker(selection: $state.settings.media.skipSeconds) {
                ForEach(Self.skipChoices(state.settings.media.skipSeconds), id: \.self) { Text("\(Int($0)) s").tag($0) }
            } label: {
                Text("Skip length")
                Text("How far a tap on the bottom left or right moves.")
            }
            .pickerStyle(.segmented)
            Toggle(isOn: $state.settings.appearance.showSongCard) {
                Text("Show the song card")
                Text("When the song changes, and after a tap or flick on the bottom strip.")
            }
            .disabled(!state.settings.appearance.showHUD)
        } header: {
            Text("Media")
        }
    }

    // MARK: Advanced

    private var advanced: some View {
        Section {
            LabeledContent {
                StatusText(kind: state.health.trackpad == nil ? .problem : .good, text: state.health.trackpad == nil ? "Not found" : "Connected")
            } label: {
                Text("Trackpad")
                Text(trackpadDetail)
            }
            LabeledContent("Touch input") {
                StatusText(
                    kind: state.health.touchesAvailable ? .good : .problem,
                    text: state.health.touchesAvailable ? "Working" : "Unavailable")
            }
            LabeledContent("Now playing") {
                StatusText(
                    kind: state.health.mediaReader ? .good : .caution,
                    text: state.health.mediaReader ? "Reading" : "Not running")
            }
            LabeledContent {
                Button("Reset…") { confirmingReset = true }
                    .disabled(state.settings.thresholds == GestureThresholds() && state.settings.calibratedAt == nil)
            } label: {
                Text("Gesture tuning")
                Text(tuningDetail)
            }
            .confirmationDialog("Reset the gesture tuning?", isPresented: $confirmingReset) {
                Button("Reset to Defaults", role: .destructive) {
                    state.settings.thresholds = GestureThresholds()
                    state.settings.calibratedAt = nil
                }
            } message: {
                Text("What calibration measured is replaced by the defaults. Zone sizes and actions stay as they are.")
            }
            LabeledContent {
                Button("Restart") { state.actions?.restart() }
            } label: {
                Text("Restart input")
                Text("Attaches the trackpad and the keyboard again, as at launch.")
            }
            LabeledContent {
                Button("Open Logs Folder") { openLogs() }
            } label: {
                Text("Touch log")
                Text("Every gesture, and every touch Edgewise turned down, with the reason.")
            }
        } header: {
            Text("Advanced")
        }
    }

    private var trackpadDetail: String {
        guard let pad = state.health.trackpad else { return "Connect a trackpad; Edgewise picks it up by itself." }
        return "\(pad.name), \(Format.size(pad.surface))"
    }

    private var tuningDetail: String {
        guard let date = state.settings.calibratedAt else { return "The defaults. Calibrate to fit them to your hand." }
        return "Calibrated \(Format.ago(date))."
    }

    private func openLogs() {
        let folder = VerdictLog.directory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    // MARK: About

    private var about: some View {
        Section {
            HStack(spacing: Theme.Space.two) {
                AppIconView(size: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Edgewise").font(Theme.Typeface.title)
                    Text(AboutInfo.version).font(Theme.Typeface.caption).foregroundStyle(.secondary)
                    Text("Free and open source under the MIT License.")
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: Theme.Space.two) {
                        Link("Source on GitHub", destination: AboutInfo.repository)
                        Link("MIT License", destination: AboutInfo.licence)
                    }
                    .font(Theme.Typeface.caption)
                    .padding(.top, 2)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, Theme.Space.half)
        } header: {
            Text("About")
        }
    }

    // MARK: Choices

    /// The offered values, plus the current one when it is not among them (from Edgewise 1 or calibration).
    static func choices(_ values: [Int], keeping current: Int) -> [Int] {
        current == 0 || values.contains(current) ? values : (values + [current]).sorted()
    }

    static func skipChoices(_ current: Double) -> [Double] {
        MediaSettings.skipChoices.contains(current) ? MediaSettings.skipChoices : (MediaSettings.skipChoices + [current]).sorted()
    }
}

/// A slider with its value beside it, for a form row.
struct ValueSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double
    let format: (Double) -> String

    var body: some View {
        HStack(spacing: Theme.Space.oneAndHalf) {
            Slider(value: Binding(get: { value }, set: { value = SliderRow.snap($0, to: step, in: range) }), in: range)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 160)
            Text(format(value))
                .font(Theme.Typeface.readout)
                .foregroundStyle(.secondary)
                .frame(minWidth: 52, alignment: .trailing)
        }
    }
}

/// A short list of levels as chips: remove one with its ×, add one with +.
struct StopsField: View {
    @Binding var stops: [Int]
    let range: ClosedRange<Int>
    let step: Int
    let unit: String
    @State private var adding = false
    @State private var candidate = 0

    var body: some View {
        HStack(spacing: 6) {
            ForEach(stops, id: \.self) { stop in
                HStack(spacing: 3) {
                    Text(verbatim: "\(stop)").font(Theme.Typeface.readoutSmall)
                    Button {
                        stops.removeAll { $0 == stop }
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 7, weight: .bold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Remove \(stop) \(unit)")
                }
                .padding(.leading, Theme.Space.one)
                .padding(.trailing, 6)
                .padding(.vertical, 3)
                .background(Capsule().fill(Ground.track))
            }
            Button {
                candidate = suggestion
                adding = true
            } label: {
                Image(systemName: "plus").font(.system(size: 9, weight: .bold))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .controlSize(.small)
            .accessibilityLabel("Add a stop")
            .popover(isPresented: $adding, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: Theme.Space.oneAndHalf) {
                    Text("Add a stop").font(Theme.Typeface.bodyStrong)
                    Stepper(value: $candidate, in: range, step: step) {
                        Text(verbatim: "\(candidate) \(unit)").font(Theme.Typeface.readout)
                    }
                    HStack {
                        Spacer()
                        Button("Add") {
                            stops = Array(Set(stops + [candidate])).sorted()
                            adding = false
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(stops.contains(candidate))
                    }
                }
                .padding(Theme.Space.two)
                .frame(width: 220)
            }
            Text(unit).font(Theme.Typeface.caption).foregroundStyle(.secondary)
        }
    }

    /// Halfway into the widest gap, on the step grid.
    private var suggestion: Int {
        let points = [range.lowerBound] + stops + [range.upperBound]
        var best = (gap: 0, middle: range.lowerBound)
        for (a, b) in zip(points, points.dropFirst()) where b - a > best.gap {
            best = (b - a, (a + b) / 2)
        }
        return min(max((best.middle / step) * step, range.lowerBound), range.upperBound)
    }
}
