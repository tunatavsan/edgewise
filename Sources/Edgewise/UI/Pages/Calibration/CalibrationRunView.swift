import EdgewiseCore
import SwiftUI

/// A step in progress: where calibration is, what to do now, the trackpad, and how each try went.
struct CalibrationRunView: View {
    let state: AppState
    let progress: CalibrationProgress
    /// Bumped by Redo step, so the typing field starts empty again.
    @State private var round = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let step = progress.step
        let settings = state.settings
        VStack(alignment: .leading, spacing: Design.Space.l) {
            StepTrack(progress: progress, settings: settings)
            HStack(alignment: .center, spacing: Design.Space.xl) {
                instruction(step: step, settings: settings)
                    .frame(maxWidth: .infinity, alignment: .leading)
                StepCounter(progress: progress)
            }
            CalibrationPad(
                settings: settings, surface: surface, live: state.live,
                focus: progress.target.map(CalibrationWords.zone), ghost: ghost
            )
            // Progress lands about 30 times a second; the drawing only changes with its target.
            .equatable()
            .frame(maxWidth: step == .typing ? 380 : 560)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Design.Space.xs)
            if step == .typing, let sentence = progress.sentence {
                TypingCard(sentence: sentence)
                    .id("\(progress.index)-\(round)")
                    .transition(.opacity)
            }
            AttemptRow(attempts: progress.attempts, positive: step.isPositive)
            controls
        }
        .animation(Motion.adaptive(Motion.select, reduceMotion: reduceMotion), value: progress.index)
    }

    private var surface: Surface { state.health.trackpad?.surface ?? .macBookPro14 }

    /// The ghost plays each new kind of target (the first left tap, the first middle tap…) until it is tried once.
    private var ghost: CalibrationTarget? {
        guard let target = progress.target else { return nil }
        return progress.attempts.contains { $0.target == target } ? nil : target
    }

    /// What to do now, sliding in from the side when it changes (fading with Reduce Motion).
    private func instruction(step: CalibrationStep, settings: EdgewiseSettings) -> some View {
        let key = "\(progress.index)-\(progress.target.map { "\($0)" } ?? "none")"
        let slide = reduceMotion
            ? AnyTransition.opacity
            : .asymmetric(
                insertion: .offset(x: 18).combined(with: .opacity), removal: .offset(x: -18).combined(with: .opacity))
        return ZStack(alignment: .leading) {
            VStack(alignment: .leading, spacing: Design.Space.xs) {
                Text(CalibrationWords.instruction(step, target: progress.target))
                    .font(.system(size: 20, weight: .semibold))
                Text(CalibrationWords.hint(step, target: progress.target, settings: settings))
                    .font(Design.Typeface.rowTitle)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .id(key)
            .transition(slide)
        }
        .animation(Motion.adaptive(Motion.select, reduceMotion: reduceMotion), value: key)
        .accessibilityElement(children: .combine)
    }

    private var controls: some View {
        HStack(spacing: Design.Space.s) {
            Button("Cancel") { state.actions?.calibration(.cancel) }
                .help("Stop calibrating. Nothing is kept.")
            Spacer(minLength: Design.Space.l)
            Button {
                round += 1
                state.actions?.calibration(.redoStep)
            } label: {
                Label("Redo step", systemImage: "arrow.counterclockwise")
            }
            .help("Forget this step's tries and start it again")
            Button {
                state.actions?.calibration(.skipStep)
            } label: {
                Label("Skip step", systemImage: "forward.end")
            }
            .help("Keep this step's tries and go on to the next")
        }
        .labelStyle(.titleAndIcon)
        .glassButton()
        .controlSize(.large)
    }
}

// MARK: - Where calibration is

/// "Step 3 of 8 · Bottom taps" over one bar per step, the current one filling as its tries or its time go by.
private struct StepTrack: View {
    let progress: CalibrationProgress
    let settings: EdgewiseSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let step = progress.step
        let category = CalibrationWords.category(step, settings: settings)
        VStack(alignment: .leading, spacing: Design.Space.s + 2) {
            HStack(spacing: Design.Space.s) {
                IconTile(symbol: CalibrationWords.symbol(step, settings: settings), tint: category.tint, size: 20)
                Text("Step \(progress.index + 1) of \(progress.steps.count)")
                    .foregroundStyle(.secondary)
                Text("·").foregroundStyle(.tertiary)
                Text(step.title)
            }
            .font(Design.Typeface.groupTitle)
            HStack(spacing: Design.Space.xs) {
                ForEach(Array(progress.steps.enumerated()), id: \.offset) { index, step in
                    segment(fill: fill(at: index), tint: tint(of: step))
                }
            }
            .frame(height: 4)
            .animation(Motion.adaptive(Motion.level, reduceMotion: reduceMotion), value: fill(at: progress.index))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(progress.index + 1) of \(progress.steps.count): \(step.title)")
    }

    private func segment(fill: Double, tint: Color) -> some View {
        Capsule()
            .fill(Palette.track)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(tint)
                        .frame(width: max(fill > 0 ? 4 : 0, proxy.size.width * fill))
                }
            }
            .clipShape(Capsule())
    }

    /// How much of a step is behind: all of a finished one, the share of tries or time of the current one.
    private func fill(at index: Int) -> Double {
        if index < progress.index { return 1 }
        if index > progress.index { return 0 }
        if let seconds = progress.secondsLeft, let duration = progress.step.duration, duration > 0 {
            return min(max(1 - seconds / duration, 0), 1)
        }
        if progress.targetCount > 0 {
            return progress.target == nil ? 1 : Double(progress.targetIndex) / Double(progress.targetCount)
        }
        return progress.step.isPositive && progress.target == nil ? 1 : 0
    }

    /// Each step fills in the colour of what its gesture does; ordinary use in plain grey.
    private func tint(of step: CalibrationStep) -> Color {
        let category = CalibrationWords.category(step, settings: settings)
        return category == .none ? Color.primary.opacity(0.45) : category.tint
    }
}

/// The current try ("4 of 9"), a countdown for a timed step, or a check once a step's tries are done.
private struct StepCounter: View {
    let progress: CalibrationProgress

    var body: some View {
        Group {
            if let seconds = progress.secondsLeft, let duration = progress.step.duration {
                Countdown(secondsLeft: seconds, duration: duration)
            } else if progress.targetCount > 0, progress.target != nil {
                HStack(alignment: .firstTextBaseline, spacing: Design.Space.xs) {
                    Text("\(min(progress.targetIndex + 1, progress.targetCount))")
                        .font(.system(size: 26, weight: .semibold).monospacedDigit())
                        .contentTransition(.numericText())
                    Text("of \(progress.targetCount)")
                        .font(Design.Typeface.readout)
                        .foregroundStyle(.secondary)
                }
                .animation(Motion.quick, value: progress.targetIndex)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "Try \(min(progress.targetIndex + 1, progress.targetCount)) of \(progress.targetCount)")
            } else if progress.step.isPositive {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Palette.positive)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel("Step done")
            }
        }
        .frame(minWidth: 64, alignment: .trailing)
    }
}

/// Seconds left in a timed step, as a ring that empties.
private struct Countdown: View {
    let secondsLeft: Double
    let duration: Double

    var body: some View {
        let fraction = min(max(secondsLeft / duration, 0), 1)
        let whole = Int(secondsLeft.rounded(.up))
        HStack(spacing: Design.Space.s) {
            VStack(alignment: .trailing, spacing: 0) {
                Text("\(whole) s")
                    .font(.system(size: 26, weight: .semibold).monospacedDigit())
                    .contentTransition(.numericText(countsDown: true))
                Text("left").font(Design.Typeface.caption).foregroundStyle(.tertiary)
            }
            ZStack {
                Circle().inset(by: 2.5).stroke(Palette.track, lineWidth: 5)
                Circle()
                    .inset(by: 2.5)
                    .trim(from: 0, to: fraction)
                    .stroke(MainPage.calibration.tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 34, height: 34)
            // Progress lands about 30 times a second; easing over that gap keeps the ring moving evenly.
            .animation(.linear(duration: CalibrationController.publishInterval * 1.5), value: fraction)
        }
        .animation(Motion.quick, value: whole)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(whole) seconds left")
    }
}

// MARK: - Tries

/// How each try went, newest last. When the row is full, older chips move out past its leading edge.
private struct AttemptRow: View {
    let attempts: [CalibrationAttempt]
    let positive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let keyed = Self.keyed(attempts)
        ZStack {
            if keyed.isEmpty {
                placeholder.transition(.opacity)
            } else {
                ChipRow(spacing: Design.Space.s - 2) {
                    ForEach(keyed, id: \.key) { item in
                        AttemptChip(outcome: item.attempt.outcome)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .asymmetric(
                                        insertion: .scale(scale: 0.6).combined(with: .opacity), removal: .opacity))
                    }
                }
                .mask {
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 36)
                        Color.black
                    }
                }
            }
        }
        .frame(height: 28)
        .frame(maxWidth: .infinity)
        .animation(Motion.adaptive(Motion.select, reduceMotion: reduceMotion), value: keyed.map(\.key))
    }

    @ViewBuilder private var placeholder: some View {
        if positive {
            Text("Your tries show up here")
                .font(Design.Typeface.caption)
                .foregroundStyle(.tertiary)
        } else {
            Label("No mistakes so far", systemImage: "checkmark")
                .font(Design.Typeface.captionStrong)
                .foregroundStyle(Palette.positive)
                .labelStyle(TightLabelStyle())
        }
    }

    /// Attempts with a stable key each: their time, and which of several at the same time.
    static func keyed(_ attempts: [CalibrationAttempt]) -> [(key: String, attempt: CalibrationAttempt)] {
        var seen: [String: Int] = [:]
        return attempts.map { attempt in
            let base = "\(attempt.step.rawValue)-\(attempt.time)"
            let count = seen[base, default: 0]
            seen[base] = count + 1
            return (key: "\(base)-\(count)", attempt: attempt)
        }
    }
}

/// "Got it", "Missed · Too slow for a tap", "Mistake · Volume slide".
private struct AttemptChip: View {
    let outcome: CalibrationAttempt.Outcome

    var body: some View {
        let look = CalibrationWords.chip(outcome)
        HStack(spacing: 5) {
            Image(systemName: look.symbol)
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 15, height: 15)
                .background(Circle().fill(look.tint))
            Text(look.label)
                .font(Design.Typeface.captionStrong)
                .foregroundStyle(look.tint)
            if let detail = look.detail {
                Text("·").font(Design.Typeface.caption).foregroundStyle(.tertiary)
                Text(detail).font(Design.Typeface.caption).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .padding(.leading, 5)
        .padding(.trailing, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(look.tint.opacity(0.1)))
        .overlay(Capsule().strokeBorder(look.tint.opacity(0.25), lineWidth: 1))
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// One line of chips, centred while they fit. Once they do not, the newest keep to the trailing edge and the oldest
/// are placed past the leading edge, where the row's clip and fade take them.
private struct ChipRow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let natural = sizes.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(sizes.count - 1, 0))
        return CGSize(width: proposal.width ?? natural, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var used: CGFloat = 0
        var first = sizes.count
        for index in sizes.indices.reversed() {
            let width = sizes[index].width + (used > 0 ? spacing : 0)
            if used + width > bounds.width { break }
            used += width
            first = index
        }
        let start = first > 0 ? bounds.maxX - used : bounds.midX - used / 2
        var x = start
        for index in first..<sizes.count {
            subviews[index].place(
                at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(sizes[index]))
            x += sizes[index].width + spacing
        }
        x = start
        for index in (0..<first).reversed() {
            x -= spacing + sizes[index].width
            subviews[index].place(
                at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(sizes[index]))
        }
    }
}

// MARK: - Typing

/// The sentence to type and a field to type it into. The part typed correctly so far turns solid.
private struct TypingCard: View {
    let sentence: String
    @State private var typed = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.m) {
            Text(shown)
                .font(.system(size: 17, weight: .medium))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(sentence)
            TextField("Type the sentence here", text: $typed)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 14))
                .focused($focused)
                .autocorrectionDisabled()
        }
        .padding(Design.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .groupSurface(radius: Design.Radius.card)
        .onAppear { focused = true }
    }

    private var shown: AttributedString {
        var text = AttributedString(sentence)
        text.foregroundColor = Color.primary.opacity(0.4)
        let matched = zip(typed, sentence).prefix { $0 == $1 }.count
        if matched > 0 {
            let end = text.index(text.startIndex, offsetByCharacters: matched)
            text[text.startIndex..<end].foregroundColor = Color.primary
        }
        return text
    }
}
