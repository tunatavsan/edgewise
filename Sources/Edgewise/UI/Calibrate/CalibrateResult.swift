import EdgewiseCore
import SwiftUI

/// The result in numbers: how each kind of attempt did under the current settings and under the suggestion, what
/// would change, and Apply or Discard. A suggestion that does no better offers no Apply. The rows arrive one after
/// another (`Motion.reveal`), so the eye reads down the table as it fills.
struct CalibrateResult: View {
    let state: AppState
    let result: CalibrationResult
    @State private var revealed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isSnapshot) private var isSnapshot

    /// The rows are in place: once the result has appeared, and at once in a snapshot, which cannot wait for them.
    private var shown: Bool { revealed || isSnapshot }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Space.three) {
                VStack(spacing: Theme.Space.one) {
                    Image(systemName: result.improves ? "checkmark.seal.fill" : "equal.circle.fill")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(result.improves ? Signal.positive : Color.secondary)
                    Text(result.improves ? "A better fit for your hand" : "Your settings already fit")
                        .font(Theme.Typeface.display)
                    Text(
                        result.improves
                            ? "The suggested settings recognise more of what you meant and less of what you did not. Nothing changes until you apply them."
                            : "No other settings would recognise your gestures better than the ones you have, so nothing needs to change."
                    )
                    .font(Theme.Typeface.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 500)
                    .fixedSize(horizontal: false, vertical: true)
                }
                if !result.everydayUseMeasured {
                    // Without the pointer and typing steps nothing says what a wider zone would fire by mistake.
                    Label(
                        "Everyday use was not measured, so no zone was made wider. Run the steps for the pointer and typing to let the suggestion widen one.",
                        systemImage: "info.circle"
                    )
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 500, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                }
                scoreTable
                if !result.changes.isEmpty { changeTable }
            }
            .frame(width: 600)
            .padding(.vertical, Theme.Space.three)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.automatic)
        .onAppear { revealed = true }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // The decision stays in reach however long the tables are.
            buttons
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Space.two)
                .background(alignment: .top) {
                    Rectangle().fill(Ground.canvas.opacity(0.96)).overlay(alignment: .top) { Divider() }
                }
        }
    }

    // MARK: Scores

    private var scoreTable: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Gesture")
                Spacer()
                Text("Now").frame(width: 64, alignment: .trailing)
                Text("Suggested").frame(width: 120, alignment: .trailing)
            }
            .font(Theme.Typeface.captionStrong)
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.Space.two)
            .padding(.vertical, Theme.Space.one)
            ForEach(Array(result.rows.enumerated()), id: \.offset) { index, row in
                Divider().opacity(0.5).padding(.leading, Theme.Space.two)
                ScoreRow(row: row)
                    .modifier(SwapEffect(role: .arriving, away: shown ? 0 : 1, distance: reduceMotion ? 0 : 8))
                    .animation(reveal(index), value: shown)
            }
        }
        .well(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    // MARK: Changes

    private var changeTable: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("What would change")
                .font(Theme.Typeface.captionStrong)
                .foregroundStyle(.secondary)
                .padding(.horizontal, Theme.Space.two)
                .padding(.vertical, Theme.Space.one)
            ForEach(Array(result.changes.enumerated()), id: \.offset) { index, change in
                Divider().opacity(0.5).padding(.leading, Theme.Space.two)
                HStack(spacing: Theme.Space.one) {
                    Text(change.name).font(Theme.Typeface.body)
                    Spacer()
                    Text(change.before).font(Theme.Typeface.readout).foregroundStyle(.secondary)
                    Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                    Text(change.after).font(Theme.Typeface.readout)
                        .frame(minWidth: 64, alignment: .trailing)
                }
                .padding(.horizontal, Theme.Space.two)
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)
                .modifier(SwapEffect(role: .arriving, away: shown ? 0 : 1, distance: reduceMotion ? 0 : 8))
                .animation(reveal(result.rows.count + index), value: shown)
            }
        }
        .well(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    /// The `index`th row's arrival: the reveal spring, a beat after the row above.
    private func reveal(_ index: Int) -> Animation {
        reduceMotion ? Motion.crossfade : Motion.reveal.animation.delay(Double(index) * Motion.revealStagger)
    }

    @ViewBuilder private var buttons: some View {
        if result.improves {
            HStack(spacing: Theme.Space.oneAndHalf) {
                Button("Discard") { state.actions?.calibration(.discard) }
                    .controlSize(.large)
                Button {
                    state.actions?.calibration(.apply)
                } label: {
                    Text("Apply Settings").font(Theme.Typeface.bodyStrong).padding(.horizontal, Theme.Space.one)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            }
        } else {
            Button {
                state.actions?.calibration(.discard)
            } label: {
                Text("Done").font(Theme.Typeface.bodyStrong).padding(.horizontal, Theme.Space.two)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
    }
}

/// One kind of attempt: its name and its count now and suggested, the difference marked.
private struct ScoreRow: View {
    let row: CalibrationRow

    var body: some View {
        HStack(spacing: Theme.Space.one) {
            Text(row.title).font(Theme.Typeface.body)
            Spacer(minLength: Theme.Space.two)
            Text(value(row.before))
                .font(Theme.Typeface.readout)
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .trailing)
            HStack(spacing: Theme.Space.one) {
                delta
                Text(value(row.after)).font(Theme.Typeface.readout)
            }
            .frame(width: 120, alignment: .trailing)
        }
        .padding(.horizontal, Theme.Space.two)
        .padding(.vertical, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.title): now \(value(row.before)), suggested \(value(row.after))")
    }

    private func value(_ count: Int) -> String {
        row.isNegative ? "\(count)" : "\(count) of \(row.total)"
    }

    /// Better is green whichever way it goes: more hits, or fewer mistakes.
    @ViewBuilder private var delta: some View {
        let change = row.after - row.before
        if change != 0 {
            let better = row.isNegative ? change < 0 : change > 0
            Text(change > 0 ? "+\(change)" : "−\(-change)")
                .font(Theme.Typeface.readoutSmall)
                .foregroundStyle(better ? Signal.positive : Signal.critical)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill((better ? Signal.positive : Signal.critical).opacity(0.14)))
        }
    }
}
