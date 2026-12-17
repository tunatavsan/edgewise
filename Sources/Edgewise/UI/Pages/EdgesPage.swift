import EdgewiseCore
import SwiftUI

/// The side edges: what each controls and how sliding feels.
struct EdgesPage: View {
    @Bindable var state: AppState

    var body: some View {
        SettingsPage(title: "Edges", subtitle: "Slide a finger up or down along a side edge to change a level.") {
            SettingsGroup(title: "Sliding") {
                SettingsRow(title: "Left edge") { edgePicker($state.settings.edges.left) }
                SettingsRow(title: "Right edge") { edgePicker($state.settings.edges.right) }
                SettingsRow(title: "Sensitivity", detail: "How much one slide along the whole edge changes.") {
                    ValueSlider(value: $state.settings.edges.sensitivity, range: 0.5...2, step: 0.1) {
                        $0.formatted(.number.precision(.fractionLength(1))) + "×"
                    }
                }
                SettingsRow(title: "Slide down to raise", detail: "Turns the direction around.") {
                    Toggle("", isOn: $state.settings.edges.inverted).toggleStyle(.switch).labelsHidden()
                }
            }

            SettingsGroup(
                title: "Brightness",
                footer: "A slow slide settles on each stop with a tick. A quick one passes straight through."
            ) {
                SettingsRow(title: "Magnetic stops", detail: "Off makes brightness fully continuous.") {
                    Toggle("", isOn: $state.settings.feel.magnets).toggleStyle(.switch).labelsHidden()
                }
                SettingsRow(title: "Stops") {
                    StopsEditor(stops: $state.settings.feel.brightnessDetents, range: 5...1000, step: 10, unit: "nits")
                }
                .disabled(!state.settings.feel.magnets)
                SettingsRow(title: "Lowest brightness", detail: "The panel goes black below about 2 %.") {
                    ValueSlider(value: $state.settings.minimumBrightness, range: 0...0.15, step: 0.01, format: Format.percent)
                }
            }

            SettingsGroup(
                title: "XDR boost",
                footer: "Pull past the top of the slide to go brighter than macOS allows, up to the panel's peak."
            ) {
                SettingsRow(title: "Brighter than maximum") {
                    Toggle("", isOn: $state.settings.brightnessBoost).toggleStyle(.switch).labelsHidden()
                }
                Group {
                    SettingsRow(title: "Boost stops") {
                        StopsEditor(stops: $state.settings.feel.boostDetents, range: 500...1590, step: 50, unit: "nits")
                    }
                    SettingsRow(title: "Turn off on battery below") {
                        Picker("", selection: $state.settings.feel.boostMinimumBattery) {
                            Text("Never").tag(0)
                            ForEach(choices([10, 20, 30, 40, 50], keeping: state.settings.feel.boostMinimumBattery), id: \.self) {
                                Text("\($0) %").tag($0)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                .disabled(!state.settings.brightnessBoost)
            }

            SettingsGroup(title: "Volume") {
                SettingsRow(
                    title: "Headphone limit",
                    detail: "With headphones, a slide or key that starts below this stops at it."
                ) {
                    ValueSlider(
                        value: Binding(
                            get: { Double(state.settings.feel.headphoneLimit) },
                            set: { state.settings.feel.headphoneLimit = Int($0) }),
                        range: 0...100, step: 5
                    ) { $0 == 0 ? "Off" : "\(Int($0)) %" }
                }
            }

            SettingsGroup(title: "Keyboard keys") {
                SettingsRow(
                    title: "Handle volume and brightness keys",
                    detail: "Shows Edgewise's levels instead of the system's, with the same stops and limits."
                ) {
                    Toggle("", isOn: $state.settings.keys.handleMediaKeys).toggleStyle(.switch).labelsHidden()
                }
                SettingsRow(title: "Each press moves", detail: "With ⌥⇧, a fifth of that.") {
                    Picker("", selection: $state.settings.keys.stepPercent) {
                        ForEach(choices([2, 5, 10, 20], keeping: state.settings.keys.stepPercent), id: \.self) {
                            Text("\($0) %").tag($0)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                .disabled(!state.settings.keys.handleMediaKeys)
            }
            if state.settings.keys.handleMediaKeys, !state.health.accessibility {
                AccessibilityNote(state: state, reason: "The keyboard's keys need Accessibility; until then the system handles them.")
            }
        }
    }

    private func edgePicker(_ binding: Binding<EdgeAction>) -> some View {
        Picker("", selection: binding) {
            ForEach(EdgeAction.allCases, id: \.self) { action in
                Text(action.title).tag(action)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    /// The offered values, plus the current one if it is not among them (a value from Edgewise 1 or calibration).
    private func choices(_ values: [Int], keeping current: Int) -> [Int] {
        current == 0 || values.contains(current) ? values : (values + [current]).sorted()
    }
}

/// A short list of levels as chips: remove one with its ×, add one with +.
struct StopsEditor: View {
    @Binding var stops: [Int]
    let range: ClosedRange<Int>
    let step: Int
    let unit: String
    @State private var adding = false
    @State private var candidate = 0

    var body: some View {
        HStack(spacing: Design.Space.xs + 2) {
            ForEach(stops, id: \.self) { stop in
                HStack(spacing: 3) {
                    Text("\(stop)").font(Design.Typeface.readout)
                    Button {
                        stops.removeAll { $0 == stop }
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Remove \(stop) \(unit)")
                }
                .padding(.leading, Design.Space.s)
                .padding(.trailing, Design.Space.xs + 2)
                .padding(.vertical, 3)
                .background(Capsule().fill(Palette.track))
            }
            Button {
                candidate = suggestion
                adding = true
            } label: {
                Image(systemName: "plus").font(.system(size: 10, weight: .bold))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .controlSize(.small)
            .accessibilityLabel("Add a stop")
            .popover(isPresented: $adding, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: Design.Space.m) {
                    Text("Add a stop").font(Design.Typeface.groupTitle)
                    Stepper(value: $candidate, in: range, step: step) {
                        Text("\(candidate) \(unit)").font(Design.Typeface.readout)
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
                .padding(Design.Space.l)
                .frame(width: 220)
            }
            Text(unit).font(Design.Typeface.caption).foregroundStyle(.secondary)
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
