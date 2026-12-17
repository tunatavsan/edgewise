import EdgewiseCore
import SwiftUI

/// Calibrate mode: fits the zones to the user's hand. Immersive while it runs: the trackpad grows, the instruction
/// is the one large line in the app, the target breathes in its hue and glides to the next zone, every attempt
/// answers at once with a chip. The scene follows `AppState.calibration` through its phases, each settling in like a
/// mode (`Motion.mode`).
struct CalibrateScene: View {
    @Bindable var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let phase = state.calibration
        ZStack {
            content(phase)
                .id(Kind(phase))
                .transition(.settle(reduceMotion: reduceMotion))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudioBackground(focus: UnitPoint(x: 0.5, y: 0.5)))
        .animation(Motion.mode.animation(reduceMotion: reduceMotion), value: Kind(phase))
    }

    @ViewBuilder private func content(_ phase: CalibrationPhase) -> some View {
        switch phase {
        case .idle: CalibrateIntro(state: state)
        case .running(let progress): CalibrateRun(state: state, progress: progress)
        case .analysing: CalibrateAnalysing()
        case .result(let result): CalibrateResult(state: state, result: result)
        case .failed(let message): CalibrateFailed(state: state, message: message)
        }
    }

    /// The phase without its payload: what decides which view shows.
    private enum Kind: Hashable {
        case idle, running, analysing, result, failed

        init(_ phase: CalibrationPhase) {
            switch phase {
            case .idle: self = .idle
            case .running: self = .running
            case .analysing: self = .analysing
            case .result: self = .result
            case .failed: self = .failed
            }
        }
    }
}

/// The trackpad width that fits `size` with `reserved` points of other content above and below it.
@MainActor func fittedPadWidth(in size: CGSize, reserved: CGFloat, surface: Surface, maximum: CGFloat) -> CGFloat {
    let aspect = CGFloat(surface.widthMillimetres / surface.heightMillimetres)
    return max(300, min(size.width - 2 * Theme.Space.eight, (size.height - reserved) * aspect, maximum))
}

// MARK: - Before starting

private struct CalibrateIntro: View {
    let state: AppState

    var body: some View {
        let steps = CalibrationStep.plan(for: state.settings)
        let surface = state.health.trackpad?.surface ?? Theme.Metrics.fallbackSurface
        GeometryReader { proxy in
            let width = fittedPadWidth(in: proxy.size, reserved: 380, surface: surface, maximum: 600)
            VStack(spacing: 0) {
                Spacer(minLength: Theme.Space.three)
                VStack(spacing: Theme.Space.one) {
                    Text("Fit Edgewise to your hand")
                        .font(Theme.Typeface.display)
                    Text(
                        "About \(CalibrationWords.minutes(steps)) minutes. Edgewise asks for each gesture a few times, then watches you use the pointer and type. It suggests new settings only if they do better, and changes nothing until you apply them."
                    )
                    .font(Theme.Typeface.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 520)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Theme.Space.three).frame(maxHeight: Theme.Space.four)
                PadView(live: state.live, settings: state.settings, surface: surface, width: width)
                Spacer(minLength: Theme.Space.three).frame(maxHeight: Theme.Space.four)
                StepPlan(steps: steps, settings: state.settings)
                Spacer(minLength: Theme.Space.three).frame(maxHeight: Theme.Space.four)
                VStack(spacing: Theme.Space.one) {
                    Button {
                        state.actions?.calibration(.start)
                    } label: {
                        Text("Start Calibration").font(Theme.Typeface.bodyStrong).padding(.horizontal, Theme.Space.two)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(state.health.trackpad == nil)
                    Text(lastCalibrated)
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: Theme.Space.three)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private var lastCalibrated: String {
        if state.health.trackpad == nil { return "Connect a trackpad to calibrate." }
        guard let date = state.settings.calibratedAt else { return "Never calibrated: the zones use their defaults." }
        return "Last calibrated \(Format.ago(date)). Gestures pause while you calibrate."
    }
}

/// The steps ahead, as a row of glyphs with their names and lengths.
private struct StepPlan: View {
    let steps: [CalibrationStep]
    let settings: EdgewiseSettings

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.one) {
            ForEach(steps, id: \.self) { step in
                let tint = CalibrationWords.category(step, settings: settings).tint
                VStack(spacing: 6) {
                    Image(systemName: CalibrationWords.symbol(step, settings: settings))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(tint)
                        .frame(height: 20)
                    Text(step.title)
                        .font(Theme.Typeface.tile)
                        .lineLimit(1)
                    Text(CalibrationWords.amount(step, settings: settings) ?? "")
                        .font(Theme.Typeface.readoutSmall)
                        .foregroundStyle(.secondary)
                }
                .frame(width: 88)
                .padding(.vertical, Theme.Space.oneAndHalf)
                .well(in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - Running

private struct CalibrateRun: View {
    let state: AppState
    let progress: CalibrationProgress
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionFrame) private var motionFrame

    var body: some View {
        let surface = state.health.trackpad?.surface ?? Theme.Metrics.fallbackSurface
        let step = progress.step
        let typing = step == .typing
        GeometryReader { proxy in
            let width = fittedPadWidth(
                in: proxy.size, reserved: typing ? 420 : 310, surface: surface, maximum: typing ? 520 : 760)
            VStack(spacing: 0) {
                StepTrack(progress: progress, previous: previous, settings: state.settings)
                    .frame(maxWidth: 760)
                    .padding(.top, Theme.Space.three)
                    .padding(.horizontal, Theme.Space.four)
                Spacer(minLength: Theme.Space.two)
                instructions
                    .padding(.horizontal, Theme.Space.four)
                if typing, let sentence = progress.sentence {
                    TypingField(sentence: sentence)
                        .frame(maxWidth: 620)
                        .padding(.top, Theme.Space.three)
                        .padding(.horizontal, Theme.Space.four)
                }
                Spacer(minLength: Theme.Space.two).frame(maxHeight: Theme.Space.four)
                PadView(
                    live: state.live, settings: state.settings, surface: surface, width: width,
                    target: progress.target.map(CalibrationWords.zone), showsMarks: false)
                Spacer(minLength: Theme.Space.two).frame(maxHeight: Theme.Space.three)
                AttemptStrip(progress: progress, previous: previous)
                    .frame(width: max(width, 440))
                Spacer(minLength: Theme.Space.two)
                controls
                    .padding(.bottom, Theme.Space.three)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .onExitCommand { state.actions?.calibration(.cancel) }
    }

    /// In a filmstrip frame of calibration moving on, the progress it moved on from.
    private var previous: (progress: CalibrationProgress, time: MotionFrame)? {
        guard let motionFrame, case .calibrationAdvances(let from) = motionFrame.scene else { return nil }
        return (from, motionFrame)
    }

    /// The instruction and its hint. A new target swaps them in place (`Motion.swap`): the old line drifts up and out,
    /// the new one rises into place.
    private var instructions: some View {
        ZStack {
            if let previous, Self.key(previous.progress) != Self.key(progress) {
                let away = previous.time.progress(Motion.swap)
                instruction(previous.progress).modifier(SwapEffect(role: .leaving, away: away, distance: 12))
                instruction(progress).modifier(SwapEffect(role: .arriving, away: 1 - away, distance: 12))
            } else {
                instruction(progress)
                    .id(Self.key(progress))
                    .transition(.swap(distance: 12, reduceMotion: reduceMotion))
            }
        }
        .animation(Motion.swap.animation(reduceMotion: reduceMotion), value: Self.key(progress))
    }

    private static func key(_ progress: CalibrationProgress) -> String {
        progress.target.map { "\($0)" } ?? progress.step.rawValue
    }

    private func instruction(_ progress: CalibrationProgress) -> some View {
        VStack(spacing: Theme.Space.one) {
            Text(CalibrationWords.instruction(progress.step, target: progress.target))
                .font(Theme.Typeface.instruction)
                .multilineTextAlignment(.center)
            Text(CalibrationWords.hint(progress.step, target: progress.target, settings: state.settings))
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 560)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var controls: some View {
        HStack(spacing: Theme.Space.one) {
            Button("Redo Step") { state.actions?.calibration(.redoStep) }
            Button("Skip Step") { state.actions?.calibration(.skipStep) }
            Spacer().frame(width: Theme.Space.three)
            Button("Cancel") { state.actions?.calibration(.cancel) }
                .keyboardShortcut(.cancelAction)
        }
        .controlSize(.regular)
    }
}

/// Every step as a short bar: done ones full, the current one filling as its attempts come in, the rest empty.
private struct StepTrack: View {
    let progress: CalibrationProgress
    var previous: (progress: CalibrationProgress, time: MotionFrame)?
    let settings: EdgewiseSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.one) {
            ForEach(Array(progress.steps.enumerated()), id: \.offset) { index, step in
                let current = index == progress.index
                let category = CalibrationWords.category(step, settings: settings)
                VStack(alignment: .leading, spacing: 6) {
                    GeometryReader { proxy in
                        Capsule().fill(Ground.track)
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(current && category != .none ? category.tint : Color.primary.opacity(0.6))
                                    .frame(width: proxy.size.width * fill(index))
                            }
                    }
                    .frame(height: 4)
                    Text(step.title)
                        .font(current ? Theme.Typeface.captionStrong : Theme.Typeface.caption)
                        .foregroundStyle(current ? .primary : .secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(step.title), \(index < progress.index ? "done" : current ? "now" : "to come")")
            }
        }
        .animation(Motion.level.animation(reduceMotion: reduceMotion), value: progress.targetIndex)
        .animation(Motion.level.animation(reduceMotion: reduceMotion), value: progress.index)
    }

    /// How full a step's bar is; in a filmstrip frame, part way from where it was.
    private func fill(_ index: Int) -> CGFloat {
        let now = Self.fill(index, progress)
        guard let previous else { return now }
        let before = Self.fill(index, previous.progress)
        return before + (now - before) * CGFloat(previous.time.progress(Motion.level))
    }

    private static func fill(_ index: Int, _ progress: CalibrationProgress) -> CGFloat {
        if index < progress.index { return 1 }
        guard index == progress.index else { return 0 }
        if let left = progress.secondsLeft, let duration = progress.step.duration, duration > 0 {
            return CGFloat(max(0, min(1, 1 - left / duration)))
        }
        guard progress.targetCount > 0 else { return 0 }
        return CGFloat(progress.targetIndex) / CGFloat(progress.targetCount)
    }
}

/// The current step's attempts as chips, the newest explained in words, and the count or the time left. A new
/// attempt's chip pops in (`Motion.pop`), its words swap in beside the chips, and the count rolls to the next number.
private struct AttemptStrip: View {
    let progress: CalibrationProgress
    var previous: (progress: CalibrationProgress, time: MotionFrame)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.two) {
            HStack(spacing: 6) {
                ForEach(Self.identified(progress.attempts)) { entry in
                    let index = entry.index
                    chip(entry.attempt)
                        .modifier(PopEffect(landed: landed(index), moves: !reduceMotion))
                        .transition(.pop(reduceMotion: reduceMotion))
                }
                if progress.attempts.isEmpty {
                    Text(progress.step.isPositive ? "Each try shows here as you make it." : "No mistakes so far.")
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(.tertiary)
                        .transition(.opacity)
                }
            }
            .animation(Motion.pop.animation(reduceMotion: reduceMotion), value: progress.attempts.count)
            ZStack(alignment: .leading) {
                if let previous, previous.progress.attempts.count != progress.attempts.count {
                    let away = previous.time.progress(Motion.swap)
                    latest(previous.progress).modifier(SwapEffect(role: .leaving, away: away, distance: 6))
                    latest(progress).modifier(SwapEffect(role: .arriving, away: 1 - away, distance: 6))
                } else {
                    latest(progress)
                        .id(progress.attempts.count)
                        .transition(.swap(distance: 6, reduceMotion: reduceMotion))
                }
            }
            .animation(Motion.swap.animation(reduceMotion: reduceMotion), value: progress.attempts.count)
            Spacer(minLength: Theme.Space.one)
            counter
        }
    }

    private func chip(_ attempt: CalibrationAttempt) -> some View {
        let look = CalibrationWords.chip(attempt.outcome)
        return Image(systemName: look.symbol)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(Circle().fill(look.tint))
            .help(look.detail.map { "\(look.label): \($0)" } ?? look.label)
            .accessibilityLabel(look.detail.map { "\(look.label): \($0)" } ?? look.label)
    }

    /// How far a chip has landed: 1, but in a filmstrip frame for the chip that just arrived.
    /// An attempt with an identity of its own: two attempts can share a frame's time (a hit and a stray fire).
    struct Entry: Identifiable {
        struct ID: Hashable {
            var time: Double
            var nth: Int
        }
        var index: Int
        var attempt: CalibrationAttempt
        var id: ID
    }

    static func identified(_ attempts: [CalibrationAttempt]) -> [Entry] {
        var seen: [Double: Int] = [:]
        return attempts.enumerated().map { index, attempt in
            let nth = seen[attempt.time, default: 0]
            seen[attempt.time] = nth + 1
            return Entry(index: index, attempt: attempt, id: .init(time: attempt.time, nth: nth))
        }
    }

    private func landed(_ index: Int) -> Double {
        guard let previous, index >= previous.progress.attempts.count else { return 1 }
        return previous.time.progress(Motion.pop)
    }

    @ViewBuilder private func latest(_ progress: CalibrationProgress) -> some View {
        if let last = progress.attempts.last {
            let look = CalibrationWords.chip(last.outcome)
            HStack(spacing: 4) {
                Text(look.label).fontWeight(.semibold).foregroundStyle(look.tint)
                if let detail = look.detail { Text(detail).foregroundStyle(.secondary) }
            }
            .font(Theme.Typeface.caption)
            .lineLimit(1)
        }
    }

    @ViewBuilder private var counter: some View {
        if let left = progress.secondsLeft {
            HStack(spacing: Theme.Space.one) {
                CountdownRing(fraction: progress.step.duration.map { left / $0 } ?? 0)
                Text("\(Int(left.rounded(.up))) s left")
                    .font(Theme.Typeface.readout)
                    .contentTransition(.digits(countsDown: true, reduceMotion: reduceMotion))
                    .animation(Motion.level.animation(reduceMotion: reduceMotion), value: Int(left.rounded(.up)))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(Int(left.rounded(.up))) seconds left")
        } else if progress.targetCount > 0 {
            let number = min(progress.targetIndex + 1, progress.targetCount)
            HStack(spacing: 0) {
                Text("\(CalibrationWords.noun(progress.step)) ")
                countNumber(number)
                Text(" of \(progress.targetCount)")
            }
            .font(Theme.Typeface.readout)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
        }
    }

    /// The attempt's number, rolling up to the next one (`Motion.level`). A filmstrip frame cannot run the system's
    /// numeric roll, so it draws the same roll by hand: the old digit rises out as the new one rises in.
    @ViewBuilder private func countNumber(_ number: Int) -> some View {
        let before = previous.map { min($0.progress.targetIndex + 1, $0.progress.targetCount) }
        if let previous, let before, before != number {
            let moved = previous.time.progress(Motion.level)
            ZStack {
                Text("\(before)").offset(y: -10 * moved).opacity(max(0, 1 - moved * 1.6))
                Text("\(number)").offset(y: 10 * (1 - moved)).opacity(min(1, max(0, moved * 1.6 - 0.3)))
            }
            .clipped()
        } else {
            Text("\(number)")
                .contentTransition(.digits(Double(number), reduceMotion: reduceMotion))
                .animation(Motion.level.animation(reduceMotion: reduceMotion), value: number)
        }
    }
}

private struct CountdownRing: View {
    let fraction: Double

    var body: some View {
        ZStack {
            Circle().stroke(Ground.track, lineWidth: 3)
            Circle()
                .trim(from: 0, to: max(0, min(1, fraction)))
                .stroke(Color.primary.opacity(0.75), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 20, height: 20)
        // A clock runs at an even pace: the one ring that moves linearly, between the engine's updates.
        .animation(.linear(duration: 0.2), value: fraction)
    }
}

/// The sentence to type and a field to type it into. The part typed correctly so far turns solid.
private struct TypingField: View {
    let sentence: String
    @State private var typed = ""
    @FocusState private var focused: Bool

    var body: some View {
        let matched = zip(typed, sentence).prefix { $0 == $1 }.count
        VStack(alignment: .leading, spacing: Theme.Space.oneAndHalf) {
            Text("\(Text(String(sentence.prefix(matched))).foregroundStyle(.primary))\(Text(String(sentence.dropFirst(matched))).foregroundStyle(.tertiary))")
                .font(.system(size: 19, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
            TextField("Type here", text: $typed)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($focused)
                .padding(.horizontal, Theme.Space.oneAndHalf)
                .padding(.vertical, Theme.Space.one)
                .well(in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        }
        .padding(Theme.Space.two)
        .well(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .onAppear { focused = true }
    }
}

// MARK: - Analysing, failed

private struct CalibrateAnalysing: View {
    var body: some View {
        VStack(spacing: Theme.Space.two) {
            ProgressView().controlSize(.large)
            Text("Weighing your touches").font(Theme.Typeface.display)
            Text("Edgewise replays everything you did under the current, the suggested and the default settings.")
                .font(Theme.Typeface.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct CalibrateFailed: View {
    let state: AppState
    let message: String

    var body: some View {
        VStack(spacing: Theme.Space.two) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(Signal.caution)
            Text(message).font(Theme.Typeface.display)
            Text("Nothing was changed. Calibration needs a trackpad that Edgewise can read.")
                .font(Theme.Typeface.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Try Again") { state.actions?.calibration(.start) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(state.health.trackpad == nil)
                .padding(.top, Theme.Space.one)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
