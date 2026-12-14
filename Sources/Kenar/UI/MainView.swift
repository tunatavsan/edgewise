import AppKit
import KenarCore
import SwiftUI

/// The main window: a glass sidebar and one glass content pane floating on a clear tray, 8 pt apart. Settings live
/// in the window as pages; there is no separate settings window.
struct MainView: View {
    enum Page: String, CaseIterable, Identifiable {
        case home, edges, feedback, calibration, general

        var id: String { rawValue }

        var title: String {
            switch self {
            case .home: "Home"
            case .edges: "Edges"
            case .feedback: "Feedback"
            case .calibration: "Calibration"
            case .general: "General"
            }
        }

        var symbol: String {
            switch self {
            case .home: "house"
            case .edges: "rectangle.split.3x1"
            case .feedback: "waveform"
            case .calibration: "scope"
            case .general: "gearshape"
            }
        }
    }

    static let size = CGSize(width: 880, height: 600)

    @Bindable var model: AppModel
    @Bindable var navigation: Navigation

    var body: some View {
        HStack(spacing: 8) {
            SidebarView(model: model, navigation: navigation)
                .frame(width: 200)
                .background { GlassSurface() }
            ZStack {
                switch navigation.page {
                case .home: HomePage(model: model, navigation: navigation)
                case .edges: EdgesPage(model: model)
                case .feedback: FeedbackPage(model: model)
                case .calibration: CalibrationPage(model: model)
                case .general: GeneralPage(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { GlassSurface() }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.pane, style: .continuous))
        }
        .padding(8)
        .frame(width: Self.size.width, height: Self.size.height)
        .ignoresSafeArea()
        .animation(Motion.page, value: navigation.page)
        .task {
            // Fresh levels and status while the window is up; equal values are not re-published.
            while !Task.isCancelled {
                model.refreshStatus()
                model.live.poll()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }
}

@MainActor @Observable final class Navigation {
    var page: MainView.Page = .home
}

// MARK: - Sidebar

private struct SidebarView: View {
    @Bindable var model: AppModel
    @Bindable var navigation: Navigation
    @Namespace private var selection

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Clears the traffic lights, which sit over the sidebar.
            Color.clear.frame(height: 44)
            ForEach(Array(MainView.Page.allCases.enumerated()), id: \.element) { index, page in
                SidebarRow(page: page, shortcut: index + 1, selected: navigation.page == page, namespace: selection) {
                    navigation.page = page
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Circle().fill(statusColor).frame(width: 7, height: 7)
                Text(statusText).font(Typo.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .frame(maxHeight: .infinity)
    }

    private var statusText: String {
        if !model.status.running { return "Not running" }
        return model.settings.enabled ? "Active" : "Paused"
    }

    private var statusColor: Color {
        if !model.status.running { return .secondary }
        return model.settings.enabled ? .green : .orange
    }
}

private struct SidebarRow: View {
    let page: MainView.Page
    let shortcut: Int
    let selected: Bool
    let namespace: Namespace.ID
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: page.symbol).font(.system(size: 14)).frame(width: 22)
                Text(page.title).font(Typo.row)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .contentShape(Rectangle())
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.12))
                        .matchedGeometryEffect(id: "selection", in: namespace)
                } else if hovering {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.05))
                }
            }
        }
        .buttonStyle(.plain)
        .keyboardShortcut(KeyEquivalent(Character("\(shortcut)")), modifiers: .command)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Home

private struct HomePage: View {
    @Bindable var model: AppModel
    var navigation: Navigation

    var body: some View {
        PageContainer(
            title: "Kenar",
            trailing: {
                HStack(spacing: 10) {
                    Text("Edge sliders").font(Typo.row).foregroundStyle(.secondary)
                    Toggle("Edge sliders", isOn: $model.settings.enabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            },
            content: {
                VStack(alignment: .leading, spacing: 16) {
                    if model.safeModeNotice {
                        Banner(
                            symbol: "exclamationmark.triangle.fill", tint: .orange,
                            text: "Kenar quit unexpectedly several times, so edge slides started switched off.",
                            actionTitle: "Turn On"
                        ) {
                            model.settings.enabled = true
                            model.safeModeNotice = false
                        }
                    }
                    if let problem = model.status.problem {
                        Banner(
                            symbol: "xmark.octagon.fill", tint: .red, text: problem, actionTitle: "Restart Connection"
                        ) { model.restart() }
                    }

                    HeroCard(model: model)

                    GlassEffectContainer(spacing: 8) {
                        HStack(spacing: 8) {
                            StatusChip(
                                symbol: "rectangle.and.hand.point.up.left", text: trackpadText,
                                state: model.status.running ? .ok : .warning)
                            StatusChip(symbol: "waveform", text: hapticsText, state: hapticsState)
                            StatusChip(symbol: "scope", text: calibrationText, state: model.settings.calibratedAt == nil ? .neutral : .ok)
                            Spacer(minLength: 0)
                        }
                    }

                    HStack(spacing: 10) {
                        Button("Calibrate…") { navigation.page = .calibration }.buttonStyle(.glass)
                        Button("Edge Settings…") { navigation.page = .edges }.buttonStyle(.glass)
                        Spacer()
                        Button("Preview HUD") { model.hud.preview(.volume, level: 0.62) }.buttonStyle(.glass)
                    }
                }
            })
    }

    private var trackpadText: String {
        guard model.status.running, let surface = model.status.surface else { return "No trackpad" }
        return "Trackpad · \(Int(surface.widthMillimetres.rounded())) × \(Int(surface.heightMillimetres.rounded())) mm"
    }

    private var hapticsText: String {
        guard model.status.haptics else { return "Haptics unavailable" }
        return model.settings.feedback.haptics ? "Haptics on" : "Haptics off"
    }

    private var hapticsState: StatusChip.State {
        guard model.status.haptics else { return .neutral }
        return model.settings.feedback.haptics ? .ok : .neutral
    }

    private var calibrationText: String {
        model.settings.calibratedAt.map { "Calibrated \($0.formatted(.dateTime.day().month(.abbreviated)))" }
            ?? "Standard thresholds"
    }
}

// MARK: - Edges

private struct EdgesPage: View {
    @Bindable var model: AppModel

    private var surface: Surface { model.status.surface ?? .macBookPro14 }

    var body: some View {
        PageContainer(
            title: "Edges",
            pinned: {
                HStack(alignment: .center, spacing: 24) {
                    TrackpadSlab(
                        engine: model.engine, surface: surface, band: model.settings.thresholds.band,
                        left: model.settings.edges.left, right: model.settings.edges.right,
                        leftLevel: level(model.settings.edges.left), rightLevel: level(model.settings.edges.right),
                        engaged: engagedEdge,
                        zones: model.zoneEdit(surface: surface),
                        dimmed: !model.settings.enabled
                    )
                    .frame(width: 250)
                    VStack(alignment: .leading, spacing: 14) {
                        edgePicker("Left edge", $model.settings.edges.left)
                        edgePicker("Right edge", $model.settings.edges.right)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            },
            content: {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(text: "Feel")
                    Plate {
                        SteppedSliderRow(
                            title: "Speed", caption: "How much of the range one full-height slide covers.",
                            value: $model.settings.edges.sensitivity, range: 0.5...2, step: 0.05, tickEvery: 0.25
                        ) { "\(Int(($0 * 100).rounded()))%" }
                        PlateDivider()
                        PlateRow(title: "Slide down to raise") {
                            Toggle("Slide down to raise", isOn: $model.settings.edges.inverted)
                                .toggleStyle(.switch).labelsHidden()
                        }
                        PlateDivider()
                        SteppedSliderRow(
                            title: "Edge width", value: $model.settings.thresholds.band, range: 0.05...0.14,
                            step: 0.005, tickEvery: 0.01
                        ) { String(format: "%.0f mm from each side", $0 * surface.widthMillimetres) }
                        PlateDivider()
                        SteppedSliderRow(
                            title: "Lowest brightness", value: $model.settings.minimumBrightness, range: 0...0.15,
                            step: 0.01, tickEvery: 0.05
                        ) { "\(Int(($0 * 100).rounded()))%" }
                    }

                    SectionHeader(text: "Bottom edge").padding(.top, 8)
                    Plate {
                        PlateRow(
                            title: "Tap for music",
                            caption: "Tap the bottom edge to play or pause. The click a tap would make is taken back; "
                                + "pressing down still clicks."
                        ) {
                            Toggle("Tap for music", isOn: $model.settings.swipe.taps)
                                .toggleStyle(.switch).labelsHidden()
                        }
                        PlateDivider()
                        PlateRow(
                            title: "Flick to change track",
                            caption: "A quick flick along the bottom edge: right for the next track, left for the previous."
                        ) {
                            Toggle("Flick to change track", isOn: $model.settings.swipe.enabled)
                                .toggleStyle(.switch).labelsHidden()
                        }
                        PlateDivider()
                        SteppedSliderRow(
                            title: "Flick zone",
                            caption: "How far up from the bottom a flick may start. The drawing above shows it; "
                                + "put a finger on the trackpad to see where yours lands.",
                            value: $model.settings.swipe.flickZone, range: SwipeSettings.flickZoneRange, step: 0.01,
                            tickEvery: 0.05
                        ) { String(format: "%.0f mm from the bottom", $0 * surface.heightMillimetres) }
                        .disabled(!model.settings.swipe.enabled)
                        PlateDivider()
                        PlateRow(
                            title: "Flick right for next",
                            caption: "Off: flick left for next, the way pages move under natural scrolling."
                        ) {
                            Toggle("Flick right for next", isOn: $model.settings.swipe.nextOnRight)
                                .toggleStyle(.switch).labelsHidden()
                        }
                        .disabled(!model.settings.swipe.enabled)
                        PlateDivider()
                        PlateRow(
                            title: "Control Spotify directly",
                            caption: "While Spotify is open, taps and flicks go to it even when a video is paused "
                                + "elsewhere. Off: they act like the keyboard's media keys."
                        ) {
                            Toggle("Control Spotify directly", isOn: $model.settings.swipe.spotifyDirect)
                                .toggleStyle(.switch).labelsHidden()
                        }
                    }

                    SectionHeader(text: "Top edge").padding(.top, 8)
                    Plate {
                        PlateRow(
                            title: "Seek in the song",
                            caption: "Slide sideways along the top edge to move through the song Spotify is playing. "
                                + "It goes there when you lift; move down off the edge to call it off."
                        ) {
                            Toggle("Seek in the song", isOn: $model.settings.swipe.seek)
                                .toggleStyle(.switch).labelsHidden()
                        }
                        PlateDivider()
                        PlateRow(
                            title: "Rest before seeking",
                            caption: "Put a finger on the top edge and keep it still for a moment; a light tick says "
                                + "a sideways slide now seeks. Moving the pointer along the top never does."
                        ) {
                            Toggle("Rest before seeking", isOn: $model.settings.swipe.seekHold)
                                .toggleStyle(.switch).labelsHidden()
                        }
                        .disabled(!model.settings.swipe.seek)
                        PlateDivider()
                        SteppedSliderRow(
                            title: "Seek strip",
                            caption: "How far down from the top a seek may start. Calibration may widen it to "
                                + "where your finger lands.",
                            value: $model.settings.thresholds.topBand,
                            range: GestureThresholds.minimumTopBand...GestureThresholds.maximumTopBand, step: 0.01,
                            tickEvery: 0.04
                        ) { String(format: "%.0f mm from the top", $0 * surface.heightMillimetres) }
                        .disabled(!model.settings.swipe.seek)
                    }

                    SectionHeader(text: "Detection").padding(.top, 8)
                    Plate {
                        SteppedSliderRow(
                            title: "Start after", value: $model.settings.thresholds.activationMillimetres,
                            range: 0.8...4, step: 0.1, tickEvery: 0.4
                        ) { String(format: "%.1f mm of movement", $0) }
                        PlateDivider()
                        SteppedSliderRow(
                            title: "Pause after typing", value: $model.settings.thresholds.keyQuietMilliseconds,
                            range: 300...2000, step: 20, tickEvery: 200
                        ) { "\(Int($0)) ms" }
                        PlateDivider()
                        SteppedSliderRow(
                            title: "Palm above", value: $model.settings.thresholds.maxContactSize, range: 0.7...2,
                            step: 0.05, tickEvery: 0.25
                        ) { String(format: "contact size %.2f", $0) }
                        PlateDivider()
                        PlateRow(title: "Standard thresholds", caption: "Calibration replaces these with values from your own touches.") {
                            Button("Restore") {
                                model.settings.thresholds = GestureThresholds()
                                model.settings.calibratedAt = nil
                            }
                            .buttonStyle(.glass)
                        }
                    }
                    SectionFooter(
                        text:
                            "Replayed recorded sessions: the standard values caught 40 of 42 slides, and 1 of 77 taps, clicks, drags, palms and scrolls started one."
                    )
                }
            })
    }

    private func edgePicker(_ title: String, _ selection: Binding<EdgeAction>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Typo.section).foregroundStyle(.secondary)
            Picker(title, selection: selection) {
                ForEach(EdgeAction.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var engagedEdge: KenarCore.Edge? {
        guard let action = model.live.engaged else { return nil }
        if model.settings.edges.left == action { return .left }
        if model.settings.edges.right == action { return .right }
        return nil
    }

    private func level(_ action: EdgeAction) -> Double? {
        switch action {
        case .volume: model.live.volume
        case .brightness: model.live.brightness
        case .off: nil
        }
    }
}

// MARK: - Feedback

private struct FeedbackPage: View {
    @Bindable var model: AppModel
    @State private var sweep: Double?
    @State private var trusted = true

    var body: some View {
        PageContainer(title: "Feedback") {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(text: "Haptics")
                Plate {
                    PlateRow(title: "Haptic ticks") {
                        Toggle("Haptic ticks", isOn: $model.settings.feedback.haptics).toggleStyle(.switch).labelsHidden()
                    }
                    PlateDivider()
                    PlateRow(title: "Strength") {
                        Picker("Strength", selection: $model.settings.feedback.strength) {
                            Text("Light").tag(HapticStrength.light)
                            Text("Medium").tag(HapticStrength.medium)
                            Text("Strong").tag(HapticStrength.strong)
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 240)
                    }
                    PlateDivider()
                    PlateRow(
                        title: "Brightness stops",
                        caption: "Settles on 100, 200, 300 and 400 nits with a tick. Volume moves in steps of 5."
                    ) {
                        Toggle("Brightness stops", isOn: $model.settings.feel.magnets)
                            .toggleStyle(.switch).labelsHidden()
                    }
                    if !model.settings.feel.magnets {
                        PlateDivider()
                        PlateRow(title: "Brightness ticks every") {
                            Picker("Tick every", selection: $model.settings.feedback.detentPercent) {
                                Text("Off").tag(0)
                                Text("5%").tag(5)
                                Text("10%").tag(10)
                                Text("25%").tag(25)
                            }
                            .pickerStyle(.segmented).labelsHidden().frame(width: 240)
                        }
                        DetentRuler(percent: model.settings.feedback.detentPercent, sweep: sweep)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 12)
                    }
                    PlateDivider()
                    PlateRow(title: "Tick when a slide starts") {
                        Toggle("Tick when a slide starts", isOn: $model.settings.feedback.tickOnStart)
                            .toggleStyle(.switch).labelsHidden()
                    }
                    PlateDivider()
                    PlateRow(title: "Try it", caption: "The ends of the range always give a firmer tick.") {
                        Button("Try", action: tryHaptics).buttonStyle(.glass)
                    }
                }
                .disabled(!model.status.haptics)
                .opacity(model.status.haptics ? 1 : 0.6)
                if !model.status.haptics {
                    SectionFooter(text: "This trackpad has no haptic engine Kenar can drive.")
                }

                SectionHeader(text: "Keys").padding(.top, 8)
                Plate {
                    PlateRow(
                        title: "Use Kenar for volume and brightness keys",
                        caption: "Shows Kenar's own level display instead of the system's."
                    ) {
                        Toggle("Use Kenar for volume and brightness keys", isOn: $model.settings.keys.handleMediaKeys)
                            .toggleStyle(.switch).labelsHidden()
                    }
                    if model.settings.keys.handleMediaKeys {
                        PlateDivider()
                        PlateRow(title: "Step per key press") {
                            Picker("Step per key press", selection: $model.settings.keys.stepPercent) {
                                Text("2%").tag(2)
                                Text("5%").tag(5)
                                Text("10%").tag(10)
                            }
                            .pickerStyle(.segmented).labelsHidden().frame(width: 160)
                        }
                        if !trusted {
                            PlateDivider()
                            PlateRow(title: "Needs Accessibility access", caption: "macOS only lets Kenar see the keys once you allow it.") {
                                Button("Open Settings") {
                                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                        NSWorkspace.shared.open(url)
                                    }
                                }
                                .buttonStyle(.glass)
                            }
                        }
                    }
                }

                SectionHeader(text: "Level Display").padding(.top, 8)
                Plate {
                    PlateRow(title: "Show the level") {
                        Toggle("Show the level", isOn: $model.settings.appearance.showHUD)
                            .toggleStyle(.switch).labelsHidden()
                    }

                    PlateDivider()
                    PlateRow(title: "Position") {
                        Picker("Position", selection: $model.settings.appearance.position) {
                            Text("Centre").tag(HUDPosition.centre)
                            Text("Above the Dock").tag(HUDPosition.bottom)
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 220)
                    }
                    PlateDivider()
                    PlateRow(
                        title: "Glass",
                        caption: "Dock and Lens bend what is behind the edges; Clear only blurs it."
                    ) {
                        Picker("Glass", selection: $model.settings.appearance.glass) {
                            Text("Dock").tag(GlassLook.dock)
                            Text("Lens").tag(GlassLook.lens)
                            Text("Clear").tag(GlassLook.clear)
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 220)
                    }
                    PlateDivider()
                    PlateRow(title: "Show the song when it changes") {
                        Toggle("Show the song when it changes", isOn: $model.settings.appearance.showSongCard)
                            .toggleStyle(.switch).labelsHidden()
                    }
                    PlateDivider()
                    SteppedSliderRow(
                        title: "Stays for", value: $model.settings.appearance.hideDelay, range: 0.4...3, step: 0.1,
                        tickEvery: 0.4
                    ) { String(format: "%.1f s after lifting", $0) }
                    PlateDivider()
                    PlateRow(title: "Preview") {
                        HStack(spacing: 8) {
                            Button("Volume") { model.hud.preview(.volume, level: 0.62) }.buttonStyle(.glass)
                            Button("Brightness") { model.hud.preview(.brightness, level: 0.8) }.buttonStyle(.glass)
                        }
                    }
                }
            }
        }
        .task {
            while !Task.isCancelled {
                let latest = model.mediaKeys?.isTrusted ?? true
                if latest != trusted { trusted = latest }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func tryHaptics() {
        let strength = model.settings.feedback.strength
        model.engine.haptics.play(.start, strength: strength)
        sweep = 0
        withAnimation(.easeInOut(duration: 0.8)) { sweep = 1 }
        Task {
            for _ in 0..<3 {
                try? await Task.sleep(for: .milliseconds(180))
                model.engine.haptics.play(.detent, strength: strength)
            }
            try? await Task.sleep(for: .milliseconds(260))
            model.engine.haptics.play(.limit, strength: strength)
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(.easeOut(duration: 0.3)) { sweep = nil }
        }
    }
}

/// The haptic detents drawn as a ruler from 0 to 100 %: a tick at every detent, longer ones at the ends, and a
/// marker that sweeps along while the test plays.
private struct DetentRuler: View {
    let percent: Int
    let sweep: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var stops: [Int] {
        guard percent > 0 else { return [0, 100] }
        return Array(stride(from: 0, through: 100, by: percent))
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .topLeading) {
                Capsule().fill(.primary.opacity(0.14)).frame(height: 3).offset(y: 20)
                ForEach(stops, id: \.self) { stop in
                    let end = stop == 0 || stop == 100
                    let passed = (sweep ?? -1) * 100 >= Double(stop)
                    Capsule()
                        .fill(passed ? Color.accentColor : Color.primary.opacity(end ? 0.7 : 0.4))
                        .frame(width: end ? 2 : 1.5, height: end ? 22 : 13)
                        .offset(x: width * Double(stop) / 100 - 1, y: end ? 10 : 15)
                        .transition(.opacity)
                }
                if let sweep {
                    Circle().fill(.white).frame(width: 12, height: 12)
                        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                        .offset(x: width * sweep - 6, y: 15)
                }
                HStack {
                    Text("0%")
                    Spacer()
                    Text("100%")
                }
                .font(.system(size: 10)).foregroundStyle(.tertiary).offset(y: 34)
            }
        }
        .frame(height: 50)
        .animation(reduceMotion ? nil : Motion.snappy, value: percent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(percent == 0 ? "Ticks at the ends only" : "A tick every \(percent) percent")
    }
}

// MARK: - General

private struct GeneralPage: View {
    @Bindable var model: AppModel
    @State private var launchAtLogin = false
    @State private var confirmReset = false

    var body: some View {
        PageContainer(title: "General") {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(text: "Startup")
                Plate {
                    PlateRow(title: "Open Kenar at login") {
                        Toggle("Open Kenar at login", isOn: $launchAtLogin).toggleStyle(.switch).labelsHidden()
                            .onChange(of: launchAtLogin) { _, value in
                                model.launchAtLogin = value
                                launchAtLogin = model.launchAtLogin
                            }
                    }
                    PlateDivider()
                    PlateRow(title: "Trackpad connection", caption: "Restart if the trackpad stopped responding.") {
                        Button("Restart") { model.restart() }.buttonStyle(.glass)
                    }
                    PlateDivider()
                    PlateRow(title: "Reset every setting", caption: "Edges, feedback and calibration go back to their standard values.") {
                        Button("Reset…", role: .destructive) { confirmReset = true }.buttonStyle(.glass)
                    }
                }

                SectionHeader(text: "About").padding(.top, 8)
                Plate {
                    PlateRow(title: "Version") {
                        Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
                            .font(Typo.value).foregroundStyle(.secondary)
                    }
                    PlateDivider()
                    PlateRow(title: "License") {
                        Text("MIT, open source").font(Typo.value).foregroundStyle(.secondary)
                    }
                }
                SectionFooter(
                    text:
                        "Kenar reads the trackpad through macOS's private multitouch framework, the same way other edge and gesture tools do. A macOS update can change it; when that happens Kenar stops reacting instead of misbehaving."
                )
            }
        }
        .onAppear { launchAtLogin = model.launchAtLogin }
        .confirmationDialog("Reset every Kenar setting?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { model.settings = Settings() }
        } message: {
            Text("Edges, feedback and calibration go back to their standard values.")
        }
    }
}
