import EdgewiseCore
import SwiftUI

/// The numbers after calibrating: each kind of try before and after, the settings that would change, and Apply.
/// When nothing would do better it says so and offers no Apply.
struct CalibrationResultView: View {
    let state: AppState
    let result: CalibrationResult

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.xl) {
            header
            if result.improves {
                HStack(alignment: .top, spacing: Design.Space.xl) {
                    ComparisonTable(rows: result.rows, compare: true)
                        .frame(maxWidth: .infinity)
                    if !result.changes.isEmpty {
                        ChangeList(changes: result.changes)
                            .frame(width: 280)
                    }
                }
            } else if !result.rows.isEmpty {
                ComparisonTable(rows: result.rows, compare: false)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: Design.Space.l) {
            IconTile(
                symbol: result.improves ? "checkmark.seal.fill" : "hand.thumbsup.fill",
                tint: result.improves ? Palette.positive : MainPage.calibration.tint, size: 40)
            VStack(alignment: .leading, spacing: Design.Space.xxs + 1) {
                Text(result.improves ? "A better fit is ready" : "Your settings already fit your hand")
                    .font(Design.Typeface.panelTitle)
                Text(Self.summary(result))
                    .font(Design.Typeface.rowTitle)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: Design.Space.s) {
                if result.improves {
                    Button("Discard") { state.actions?.calibration(.discard) }
                        .glassButton()
                    Button("Apply") { state.actions?.calibration(.apply) }
                        .glassButton(prominent: true)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Start again") { state.actions?.calibration(.start) }
                        .glassButton()
                    Button("Done") { state.actions?.calibration(.discard) }
                        .glassButton(prominent: true)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.large)
        }
        .padding(Design.Space.l)
        .groupSurface(radius: Design.Radius.card)
    }

    /// The totals in one or two sentences.
    static func summary(_ result: CalibrationResult) -> String {
        let tries = result.rows.filter { !$0.isNegative }
        let mistakes = result.rows.filter(\.isNegative)
        let total = tries.reduce(0) { $0 + $1.total }
        let caughtBefore = tries.reduce(0) { $0 + $1.before }, caughtAfter = tries.reduce(0) { $0 + $1.after }
        let wrongBefore = mistakes.reduce(0) { $0 + $1.before }, wrongAfter = mistakes.reduce(0) { $0 + $1.after }
        guard total > 0 || !mistakes.isEmpty else { return "No tries were recorded, so there is nothing to compare." }
        guard result.improves else {
            return "Edgewise caught \(caughtBefore) of \(total) tries with \(count(wrongBefore, "mistake")). No change would do better."
        }
        let caught =
            caughtAfter == caughtBefore
            ? "Catches \(caughtAfter) of \(total) tries, as now."
            : "Catches \(caughtAfter) of \(total) tries, \(caughtAfter > caughtBefore ? "up" : "down") from \(caughtBefore)."
        let wrong =
            wrongAfter == wrongBefore
            ? "Mistakes: \(wrongAfter), as now."
            : "Mistakes: \(wrongAfter), \(wrongAfter < wrongBefore ? "down" : "up") from \(wrongBefore)."
        return "\(caught) \(wrong)"
    }

    private static func count(_ value: Int, _ noun: String) -> String {
        value == 1 ? "1 \(noun)" : "\(value) \(noun)s"
    }
}

/// Each kind of try: how the current settings did and, when comparing, how the proposal does.
private struct ComparisonTable: View {
    let rows: [CalibrationRow]
    let compare: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.s) {
            HStack(spacing: Design.Space.m) {
                Text(compare ? "Before and after" : "How your settings did")
                    .font(Design.Typeface.groupTitle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("Now")
                    .frame(width: ResultRow.valueWidth, alignment: .trailing)
                if compare {
                    Color.clear.frame(width: ResultRow.arrowWidth, height: 1)
                    Text("Tuned")
                        .frame(width: ResultRow.valueWidth, alignment: .leading)
                    Color.clear.frame(width: ResultRow.deltaWidth, height: 1)
                }
            }
            .font(Design.Typeface.captionStrong)
            .foregroundStyle(.secondary)
            .padding(.leading, Design.Space.xs)
            .padding(.trailing, Design.Space.m)
            SettingsGroup {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    ResultRow(row: row, compare: compare)
                }
            }
            // The highlight of an improved row follows the group's rounded corners.
            .clipShape(RoundedRectangle(cornerRadius: Design.Radius.group, style: .continuous))
        }
    }
}

private struct ResultRow: View {
    let row: CalibrationRow
    let compare: Bool

    static let valueWidth: CGFloat = 52
    static let arrowWidth: CGFloat = 12
    static let deltaWidth: CGFloat = 36

    var body: some View {
        let gain = row.isNegative ? row.before - row.after : row.after - row.before
        HStack(spacing: Design.Space.m) {
            Text(row.title)
                .font(Design.Typeface.rowTitle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(value(row.before))
                .font(Design.Typeface.readout)
                .foregroundStyle(compare ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .frame(width: Self.valueWidth, alignment: .trailing)
            if compare {
                Image(systemName: "arrow.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: Self.arrowWidth)
                Text(value(row.after))
                    .font(Design.Typeface.readout.weight(.semibold))
                    .foregroundStyle(tone(gain))
                    .frame(width: Self.valueWidth, alignment: .leading)
                ZStack(alignment: .trailing) {
                    Color.clear
                    if gain != 0 {
                        Badge(text: delta(gain), tint: gain > 0 ? Palette.positive : Palette.caution)
                    }
                }
                .frame(width: Self.deltaWidth, height: 16)
            }
        }
        .padding(.horizontal, Design.Space.m)
        .frame(minHeight: 36)
        .background(compare && gain > 0 ? Palette.positive.opacity(0.07) : .clear)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(gain))
    }

    /// "5/6" for tries, "2" for mistakes.
    private func value(_ count: Int) -> String {
        row.isNegative ? "\(count)" : "\(count)/\(row.total)"
    }

    /// "+1" more caught, "−2" fewer mistakes: the sign follows the count, the colour says whether it is better.
    private func delta(_ gain: Int) -> String {
        let change = row.isNegative ? row.after - row.before : gain
        return change > 0 ? "+\(change)" : "−\(-change)"
    }

    private func tone(_ gain: Int) -> AnyShapeStyle {
        if gain > 0 { return AnyShapeStyle(Palette.positive) }
        if gain < 0 { return AnyShapeStyle(Palette.caution) }
        return AnyShapeStyle(.primary)
    }

    private func accessibilityText(_ gain: Int) -> String {
        guard compare else { return "\(row.title): \(value(row.before))" }
        return "\(row.title): \(value(row.before)) now, \(value(row.after)) tuned"
    }
}

/// The settings the proposal changes, old value to new.
private struct ChangeList: View {
    let changes: [CalibrationChange]

    var body: some View {
        SettingsGroup(title: "Changes", footer: "Only these change. You can still adjust them by hand.") {
            ForEach(Array(changes.enumerated()), id: \.offset) { _, change in
                VStack(alignment: .leading, spacing: Design.Space.xxs) {
                    Text(change.name).font(Design.Typeface.rowTitle)
                    HStack(spacing: Design.Space.xs + 2) {
                        Text(change.before).foregroundStyle(.secondary)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                        Text(change.after).fontWeight(.semibold)
                    }
                    .font(Design.Typeface.readout)
                }
                .padding(.horizontal, Design.Space.m)
                .padding(.vertical, Design.Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(change.name): \(change.before) to \(change.after)")
            }
        }
    }
}

/// While the recording is analysed: a calm wait, a second or two.
struct CalibrationAnalysingView: View {
    var body: some View {
        VStack(spacing: Design.Space.l) {
            ProgressView()
                .controlSize(.regular)
            VStack(spacing: Design.Space.xs) {
                Text("Working out your settings").font(Design.Typeface.panelTitle)
                Text("Replaying every touch under your current settings and a tuned set.")
                    .font(Design.Typeface.rowTitle)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 72)
        .groupSurface(radius: Design.Radius.card)
        .accessibilityElement(children: .combine)
    }
}

/// Calibration could not start or stopped on its own.
struct CalibrationFailedView: View {
    let state: AppState
    let message: String

    var body: some View {
        Banner(kind: .problem, title: message, message: explanation) {
            Button("Try again") { state.actions?.calibration(.start) }
        }
    }

    private var explanation: String {
        state.health.trackpad == nil
            ? "Connect a trackpad, or restart Edgewise if one is connected. Nothing was changed."
            : "Nothing was changed."
    }
}
