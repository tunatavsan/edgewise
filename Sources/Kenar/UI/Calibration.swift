import AppKit
import KenarCore
import SwiftUI

/// One calibration step: what to do, how many times, and which touches count.
struct CalibrationStep: Identifiable {
    let task: CalibrationTask
    let title: String
    let instruction: String
    let symbol: String
    let target: Int
    let focus: KenarCore.Edge?

    var id: CalibrationTask { task }

    static let all: [CalibrationStep] = [
        CalibrationStep(
            task: .slideRight, title: "Slide on the right edge",
            instruction: "Put one finger on the right edge and slide it up or down, the way you would change the volume. Lift between slides.",
            symbol: "arrow.up.and.down", target: 8, focus: .right),
        CalibrationStep(
            task: .slideLeft, title: "Slide on the left edge",
            instruction: "Now the same on the left edge, the way you would change the brightness.",
            symbol: "arrow.up.and.down", target: 8, focus: .left),
        CalibrationStep(
            task: .fine, title: "Small adjustments",
            instruction: "Make short, careful moves on either edge, only a few millimetres each, as if nudging the level by a step.",
            symbol: "dial.low", target: 6, focus: nil),
        CalibrationStep(
            task: .seekTop, title: "Slide along the top edge",
            instruction: "Put one finger on the top edge of the trackpad, the one nearest the keyboard, keep it still until a light tick, then slide it sideways, the way you would move through a song. Lift between slides.",
            symbol: "arrow.left.and.right", target: 8, focus: nil),
        CalibrationStep(
            task: .flickBottom, title: "Flick along the bottom edge",
            instruction: "Put one finger near the bottom of the trackpad, where it feels natural, and flick it quickly sideways, the way you would skip a song. Lift while still moving. Flick both ways.",
            symbol: "forward.end.alt", target: 8, focus: nil),
        CalibrationStep(
            task: .tap, title: "Tap anywhere",
            instruction: "Tap the trackpad lightly, including near the edges. These must never change anything.",
            symbol: "hand.tap", target: 8, focus: nil),
        CalibrationStep(
            task: .click, title: "Click",
            instruction: "Press the trackpad down to click, a few times near each edge.",
            symbol: "cursorarrow.click", target: 6, focus: nil),
        CalibrationStep(
            task: .drag, title: "Click and drag",
            instruction: "Press, hold and drag as if selecting text, starting near the edges too.",
            symbol: "hand.draw", target: 3, focus: nil),
        CalibrationStep(
            task: .typing, title: "Type normally",
            instruction: "Type the sentence below with your hands resting as they usually do. Kenar learns your typing rhythm and how your palms touch the trackpad.",
            symbol: "keyboard", target: 60, focus: nil),
        CalibrationStep(
            task: .twoFinger, title: "Scroll with two fingers",
            instruction: "Scroll up and down with two fingers, also close to the edges.",
            symbol: "scroll", target: 5, focus: nil),
    ]
}

@MainActor @Observable final class CalibrationModel {
    enum Phase {
        case intro
        case step(Int)
        case results(CalibrationResult)
    }

    var phase: Phase = .intro
    var count = 0
    var typed = ""
    private(set) var justFinished = false
    /// Finished touches in a row that did not count for the step; the page hints after a few.
    private(set) var rejectedStreak = 0

    private var recordings: [CalibrationTask: [Frame]] = [:]
    private var keyPresses: [Double] = []
    private var touch: [Frame] = []
    private var timer: Timer?
    private var keyMonitor: Any?
    private let engine: Engine
    private let surface: () -> Surface

    static let sentence = "The quick brown fox jumps over the lazy dog while my hands rest on the trackpad."

    init(engine: Engine, surface: @escaping () -> Surface) {
        self.engine = engine
        self.surface = surface
    }

    var currentStep: CalibrationStep? {
        if case .step(let index) = phase { return CalibrationStep.all[index] }
        return nil
    }

    func begin() {
        recordings = [:]
        keyPresses = []
        engine.setMode(.recording)
        CalibrationShield.raise()
        go(to: 0)
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func cancel() {
        stop()
        phase = .intro
    }

    /// The page went away: stop recording, and drop a half-done calibration.
    func leave() {
        stop()
        if case .step = phase { phase = .intro }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        removeKeyMonitor()
        engine.setMode(.live)
        CalibrationShield.lower()
    }

    func redo() {
        guard let step = currentStep else { return }
        recordings[step.task] = []
        if step.task == .typing {
            keyPresses = []
            typed = ""
        }
        count = 0
        rejectedStreak = 0
        justFinished = false
    }

    func skip() {
        advance()
    }

    /// Opens step `index` directly, for the off-screen snapshot.
    func preview(_ index: Int) {
        go(to: index)
    }

    private func go(to index: Int) {
        phase = .step(index)
        count = 0
        rejectedStreak = 0
        touch = []
        justFinished = false
        _ = engine.drainRecorded()
        if CalibrationStep.all[index].task == .typing {
            typed = ""
            installKeyMonitor()
        } else {
            removeKeyMonitor()
        }
    }

    private func advance() {
        guard case .step(let index) = phase else { return }
        if index + 1 < CalibrationStep.all.count {
            go(to: index + 1)
        } else {
            finish()
        }
    }

    private func finish() {
        stop()
        let list = CalibrationStep.all.map { step in
            CalibrationRecording(
                task: step.task, frames: recordings[step.task] ?? [],
                keyPresses: step.task == .typing ? keyPresses : [])
        }
        phase = .results(CalibrationAnalysis.analyse(list, surface: surface()))
    }

    private func tick() {
        CalibrationShield.beat()
        guard let step = currentStep else { return }
        let frames = engine.drainRecorded()
        guard !frames.isEmpty else { return }
        // About four minutes of frames per step; a step left running longer keeps its first part.
        if recordings[step.task, default: []].count < 30_000 { recordings[step.task, default: []] += frames }
        guard step.task != .typing else { return }
        for frame in frames {
            if frame.contacts.isEmpty {
                if !touch.isEmpty, counts(touch, for: step.task) {
                    register()
                } else if !touch.isEmpty, !justFinished {
                    rejectedStreak += 1
                }
                touch = []
            } else {
                touch.append(frame)
            }
        }
    }

    private func register() {
        guard let step = currentStep, !justFinished else { return }
        count += 1
        rejectedStreak = 0
        if count >= step.target { complete() }
    }

    private func complete() {
        justFinished = true
        Task {
            try? await Task.sleep(for: .seconds(0.8))
            guard justFinished, timer != nil else { return }
            advance()
        }
    }

    /// Whether a finished touch is the kind the step asks for.
    private func counts(_ frames: [Frame], for task: CalibrationTask) -> Bool {
        guard let first = frames.first?.contacts.first, let last = frames.last else { return false }
        let size = surface()
        let id = first.id
        let path = frames.compactMap { $0.contacts.first(where: { $0.id == id }) }
        let ys = path.map(\.y)
        let xs = path.map(\.x)
        let vertical = ((ys.max() ?? 0) - (ys.min() ?? 0)) * size.heightMillimetres
        let horizontal = ((xs.max() ?? 0) - (xs.min() ?? 0)) * size.widthMillimetres
        let duration = last.time - (frames.first?.time ?? last.time)
        let clicked = frames.contains(where: \.buttonDown)
        let fingers = frames.map(\.contacts.count).max() ?? 0
        let onEdge = first.x < 0.12 || first.x > 0.88
        switch task {
        case .slideRight: return first.x > 0.88 && vertical >= 8 && fingers == 1
        case .slideLeft: return first.x < 0.12 && vertical >= 8 && fingers == 1
        case .fine: return onEdge && vertical >= 1 && fingers == 1
        case .seekTop: return 1 - first.y <= 0.3 && horizontal >= 8 && fingers == 1 && !clicked
        case .flickBottom: return first.y <= 0.5 && horizontal >= 5 && fingers == 1 && !clicked
        case .tap: return duration < 350 && !clicked
        case .click: return clicked
        case .drag: return clicked && max(vertical, horizontal) >= 10
        case .twoFinger: return fingers >= 2 && vertical >= 5
        case .typing: return false
        }
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let step = self.currentStep, step.task == .typing, !self.justFinished else { return }
                self.keyPresses.append(event.timestamp * 1000)
                self.count = self.keyPresses.count
                if self.count >= step.target { self.complete() }
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

struct CalibrationPage: View {
    @Bindable var model: AppModel
    @State private var calibration: CalibrationModel
    @FocusState private var typingFocused: Bool

    init(model: AppModel) {
        self.model = model
        let engine = model.engine
        let calibration = CalibrationModel(engine: engine) { engine.currentStatus.surface ?? .macBookPro14 }
        if SnapshotMode.calibrationPreview == 1 { calibration.begin() }
        if SnapshotMode.calibrationPreview == 3 {
            calibration.begin()
            calibration.preview(CalibrationStep.all.firstIndex { $0.task == .seekTop } ?? 0)
        }
        if SnapshotMode.calibrationPreview == 2 {
            let empty = CalibrationStep.all.map { CalibrationRecording(task: $0.task, frames: [], keyPresses: []) }
            calibration.phase = .results(CalibrationAnalysis.analyse(empty, surface: .macBookPro14))
        }
        _calibration = State(initialValue: calibration)
    }

    private var surface: Surface { model.status.surface ?? .macBookPro14 }

    var body: some View {
        PageContainer(title: title) {
            switch calibration.phase {
            case .intro: intro(calibration)
            case .step: if let step = calibration.currentStep { stepView(step, calibration) }
            case .results(let result): results(result, calibration)
            }
        }
        .onDisappear { calibration.leave() }
    }

    private var title: String {
        if case .results = calibration.phase { return "Calibration Result" }
        return "Calibration"
    }

    private func slab(
        focus: KenarCore.Edge?, ghost: KenarCore.Edge?, top: Bool = false, bottom: Bool = false, pulse: Int = 0
    ) -> some View {
        TrackpadSlab(
            engine: model.engine, surface: surface, band: model.settings.thresholds.band,
            left: model.settings.edges.left, right: model.settings.edges.right, focus: focus, ghost: ghost,
            topStrip: top ? 0.14 : nil, bottomStrip: bottom ? 0.22 : nil, pulse: pulse)
    }

    // MARK: Intro

    private func intro(_ calibration: CalibrationModel) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .center, spacing: 28) {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Two minutes of ordinary touches teach Kenar the difference between a slide and everything else your hands do.")
                        .font(Typo.row).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    IntroPoint(
                        symbol: "list.number",
                        text: "Nine short steps: edge slides, seeking along the top, taps, clicks, drags, typing and scrolling.")
                    IntroPoint(symbol: "forward.fill", text: "Each step moves on by itself when it has enough touches.")
                    IntroPoint(symbol: "checkmark.shield", text: "Nothing changes until you accept the result.")
                    if let date = model.settings.calibratedAt {
                        StatusChip(
                            symbol: "scope", text: "Last calibrated \(date.formatted(date: .abbreviated, time: .shortened))",
                            state: .ok)
                    }
                    HStack(spacing: 12) {
                        Button {
                            calibration.begin()
                        } label: {
                            Label("Start Calibration", systemImage: "play.fill").padding(.horizontal, 8)
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                        .disabled(!model.status.running)
                        if !model.status.running {
                            Text("Connect a trackpad first.").font(Typo.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 4)
                }
                .frame(width: 296, alignment: .leading)
                slab(focus: nil, ghost: .right).frame(width: 284)
            }
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(text: "What you will do")
                HStack(spacing: 8) {
                    ForEach(CalibrationStep.all) { step in
                        VStack(spacing: 6) {
                            Image(systemName: step.symbol).font(.system(size: 16)).frame(width: 40, height: 40)
                                .background(.primary.opacity(0.06), in: Circle())
                            Text(shortTitle(step)).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(step.title)
                    }
                }
            }
        }
    }

    private func shortTitle(_ step: CalibrationStep) -> String {
        switch step.task {
        case .slideRight: "Right"
        case .slideLeft: "Left"
        case .fine: "Small"
        case .seekTop: "Top"
        case .flickBottom: "Bottom"
        case .tap: "Tap"
        case .click: "Click"
        case .drag: "Drag"
        case .typing: "Type"
        case .twoFinger: "Scroll"
        }
    }

    // MARK: Step

    private func stepView(_ step: CalibrationStep, _ calibration: CalibrationModel) -> some View {
        let index = CalibrationStep.all.firstIndex { $0.task == step.task } ?? 0
        let typing = step.task == .typing
        let slideStep = step.task == .slideLeft || step.task == .slideRight
        return VStack(alignment: .leading, spacing: 16) {
            StepRail(
                index: index, total: CalibrationStep.all.count,
                progress: Double(min(calibration.count, step.target)) / Double(step.target))

            StepHeader(step: step, count: calibration.count, done: calibration.justFinished)
                .id(step.task)
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 16)), removal: .identity))

            // One slab for every step: only the emphasised band changes, so nothing is rebuilt between steps.
            slab(
                focus: step.focus, ghost: slideStep && calibration.count == 0 ? step.focus : nil,
                top: step.task == .seekTop, bottom: step.task == .flickBottom, pulse: typing ? 0 : calibration.count
            )
            .frame(maxHeight: typing ? 150 : 250)
            .frame(maxWidth: .infinity)

            if typing { typingBlock(calibration) }

            HStack(spacing: 12) {
                Text("\(min(calibration.count, step.target)) / \(step.target)")
                    .font(Typo.value).foregroundStyle(.secondary)
                if calibration.justFinished {
                    Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                } else if calibration.rejectedStreak >= 3 {
                    Label("That one did not count. Follow the instruction above.", systemImage: "info.circle")
                        .font(Typo.caption).foregroundStyle(.secondary)
                        .transition(.opacity)
                }
                Spacer()
                Button("Redo") { calibration.redo() }.buttonStyle(.glass)
                Button("Skip") { calibration.skip() }.buttonStyle(.glass)
                Button("Cancel", role: .cancel) { calibration.cancel() }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            .animation(Motion.snappy, value: calibration.justFinished)
            .animation(Motion.snappy, value: calibration.rejectedStreak >= 3)
        }
        .animation(.easeOut(duration: 0.22), value: index)
        .task(id: step.task) {
            if typing {
                try? await Task.sleep(for: .milliseconds(150))
                typingFocused = true
            }
        }
    }

    private func typingBlock(_ calibration: CalibrationModel) -> some View {
        let sentence = CalibrationModel.sentence
        let typedCount = min(calibration.typed.count, sentence.count)
        let done = String(sentence.prefix(typedCount))
        let rest = String(sentence.dropFirst(typedCount))
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(Text(done).foregroundStyle(.primary))\(Text(rest).foregroundStyle(.tertiary))")
                .font(.system(size: 14, design: .monospaced))
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            TextField("Type here", text: Binding(get: { calibration.typed }, set: { calibration.typed = $0 }))
                .textFieldStyle(.plain)
                .font(.system(size: 14, design: .monospaced))
                .focused($typingFocused)
                .padding(10)
                .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    // MARK: Results

    private func results(_ result: CalibrationResult, _ calibration: CalibrationModel) -> some View {
        let current = model.settings.thresholds
        let score = result.score
        let standard = result.defaultScore
        func rate(_ part: Int, _ whole: Int) -> Double { whole == 0 ? 0 : Double(part) / Double(whole) }
        let caught = score.slides == 0 ? 1 : rate(score.slidesCaught, score.slides)
        return VStack(alignment: .leading, spacing: 16) {
            Text("Every recorded touch was replayed through the slide detector.")
                .font(Typo.row).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                DialTile(
                    title: "Slides recognised", value: "\(score.slidesCaught) / \(score.slides)", fraction: caught,
                    good: score.slides == 0 || caught >= 0.85)
                DialTile(
                    title: "Other touches that would trigger", value: "\(score.falseStarts) / \(score.others)",
                    fraction: 1 - rate(score.falseStarts, score.others), good: score.falseStarts == 0)
            }
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(text: "Compared with the standard thresholds")
                Plate {
                    CompareRow(
                        title: "Slides recognised", standard: standard.slides == 0 ? 1 : rate(standard.slidesCaught, standard.slides),
                        calibrated: caught, standardText: "\(standard.slidesCaught) / \(standard.slides)",
                        calibratedText: "\(score.slidesCaught) / \(score.slides)")
                    PlateDivider()
                    CompareRow(
                        title: "False triggers (fewer is better)", standard: rate(standard.falseStarts, standard.others),
                        calibrated: rate(score.falseStarts, score.others), standardText: "\(standard.falseStarts) / \(standard.others)",
                        calibratedText: "\(score.falseStarts) / \(score.others)")
                }
                if let seeks = result.seekScore, let plain = result.defaultSeekScore {
                    Plate {
                        CompareRow(
                            title: "Seeks along the top recognised", standard: rate(plain.slidesCaught, plain.slides),
                            calibrated: rate(seeks.slidesCaught, seeks.slides),
                            standardText: "\(plain.slidesCaught) / \(plain.slides)",
                            calibratedText: "\(seeks.slidesCaught) / \(seeks.slides)")
                        PlateDivider()
                        CompareRow(
                            title: "Other touches that would seek", standard: rate(plain.falseStarts, plain.others),
                            calibrated: rate(seeks.falseStarts, seeks.others),
                            standardText: "\(plain.falseStarts) / \(plain.others)",
                            calibratedText: "\(seeks.falseStarts) / \(seeks.others)")
                    }
                }
                if let flicks = result.flickScore, let plain = result.defaultFlickScore {
                    Plate {
                        CompareRow(
                            title: "Flicks along the bottom recognised", standard: rate(plain.slidesCaught, plain.slides),
                            calibrated: rate(flicks.slidesCaught, flicks.slides),
                            standardText: "\(plain.slidesCaught) / \(plain.slides)",
                            calibratedText: "\(flicks.slidesCaught) / \(flicks.slides)")
                        PlateDivider()
                        CompareRow(
                            title: "Other touches that would skip", standard: rate(plain.falseStarts, plain.others),
                            calibrated: rate(flicks.falseStarts, flicks.others),
                            standardText: "\(plain.falseStarts) / \(plain.others)",
                            calibratedText: "\(flicks.falseStarts) / \(flicks.others)")
                    }
                }
                Plate {
                    DisclosureGroup("Details") {
                        VStack(alignment: .leading, spacing: 8) {
                            detail("Largest finger contact", String(format: "%.2f", result.fingerSize))
                            if let palm = result.palmSize { detail("Typical palm contact", String(format: "%.2f", palm)) }
                            detail(
                                "Contacts treated as a palm above",
                                String(format: "%.2f  (now %.2f)", result.thresholds.maxContactSize, current.maxContactSize))
                            if let gap = result.typingGap { detail("Longest pause between keys while typing", "\(Int(gap)) ms") }
                            detail(
                                "Palm-shaped contacts drawn out past",
                                String(
                                    format: "%.2f  (now %.2f)", result.thresholds.palmElongation,
                                    current.palmElongation))
                            if let landing = result.topLanding {
                                detail("Your seeks landed within", String(format: "%.1f mm of the top", landing))
                            }
                            detail(
                                "Seeks start within",
                                String(
                                    format: "%.1f mm of the top  (now %.1f mm)",
                                    result.thresholds.topBand * surface.heightMillimetres,
                                    current.topBand * surface.heightMillimetres))
                            if let landing = result.bottomLanding, let zone = result.flickZone {
                                detail("Your flicks landed within", String(format: "%.1f mm of the bottom", landing))
                                detail(
                                    "Flicks start within",
                                    String(
                                        format: "%.1f mm of the bottom  (now %.1f mm)",
                                        zone * surface.heightMillimetres,
                                        model.settings.swipe.flickZone * surface.heightMillimetres))
                            }
                            detail(
                                "Slides wait after the last key press",
                                "\(Int(result.thresholds.keyQuietMilliseconds)) ms  (now \(Int(current.keyQuietMilliseconds)) ms)")
                        }
                        .padding(.top, 8)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            HStack(spacing: 12) {
                Button {
                    model.settings.thresholds = result.thresholds
                    if let zone = result.flickZone { model.settings.swipe.flickZone = zone }
                    model.settings.calibratedAt = Date()
                    calibration.phase = .intro
                } label: {
                    Text("Use These Settings").padding(.horizontal, 8)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                Button("Keep Current") { calibration.phase = .intro }
                    .buttonStyle(.glass)
                    .controlSize(.large)
            }
        }
    }

    private func detail(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(Typo.caption).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(Typo.caption.monospacedDigit())
        }
    }
}

// MARK: - Pieces

private struct IntroPoint: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 20)
            Text(text).font(Typo.row).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Eight capsules, one per step: finished ones full, the current one filling with the count.
private struct StepRail: View {
    let index: Int
    let total: Int
    let progress: Double

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<total, id: \.self) { item in
                Capsule().fill(.primary.opacity(0.12)).frame(height: 6)
                    .overlay(alignment: .leading) {
                        GeometryReader { proxy in
                            Capsule().fill(Color.accentColor)
                                .frame(width: proxy.size.width * (item < index ? 1 : (item == index ? progress : 0)))
                                .animation(Motion.live, value: progress)
                                .animation(Motion.snappy, value: index)
                        }
                    }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(index + 1) of \(total)")
    }
}

private struct ProgressRing: View {
    let fraction: Double
    let symbol: String
    var size: CGFloat = 64
    var lineWidth: CGFloat = 4
    var tint: Color = .accentColor

    var body: some View {
        ZStack {
            Circle().stroke(.primary.opacity(0.12), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(fraction, 0), 1))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(Motion.live, value: fraction)
            Image(systemName: symbol)
                .font(.system(size: size * 0.34, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: size, height: size)
    }
}

private struct StepHeader: View {
    let step: CalibrationStep
    let count: Int
    let done: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            ProgressRing(fraction: Double(min(count, step.target)) / Double(step.target), symbol: done ? "checkmark" : step.symbol,
                         tint: done ? .green : .accentColor)
            VStack(alignment: .leading, spacing: 4) {
                Text(step.title).font(.system(size: 20, weight: .semibold))
                Text(step.instruction).font(Typo.row).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 64)
    }
}

private struct DialTile: View {
    let title: String
    let value: String
    let fraction: Double
    let good: Bool

    var body: some View {
        HStack(spacing: 14) {
            ProgressRing(
                fraction: fraction, symbol: good ? "checkmark" : "exclamationmark", size: 56, lineWidth: 5,
                tint: good ? .green : .orange)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Typo.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(value).font(Typo.numeral(26))
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kenarGlass(.regular.tint((good ? Color.green : Color.orange).opacity(0.10)), in: RoundedRectangle(cornerRadius: Theme.Radius.plate, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Two bars for one measure: the standard thresholds against the calibrated ones.
private struct CompareRow: View {
    let title: String
    let standard: Double
    let calibrated: Double
    let standardText: String
    let calibratedText: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Typo.row)
            bar("Standard", standard, standardText, .secondary)
            bar("Calibrated", calibrated, calibratedText, .accentColor)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private func bar(_ label: String, _ fraction: Double, _ text: String, _ tint: Color) -> some View {
        HStack(spacing: 10) {
            Text(label).font(Typo.caption).foregroundStyle(.secondary).frame(width: 66, alignment: .leading)
            Capsule().fill(.primary.opacity(0.10)).frame(height: 6)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule().fill(tint).frame(width: max(fraction > 0 ? 6 : 0, proxy.size.width * min(fraction, 1)))
                    }
                }
            Text(text).font(Typo.caption.monospacedDigit()).frame(width: 56, alignment: .trailing)
        }
    }
}
