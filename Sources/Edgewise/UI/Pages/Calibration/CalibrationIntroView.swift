import EdgewiseCore
import SwiftUI

/// Before calibrating: what it does, the steps it will run for these settings, how long it takes, when it last ran.
struct CalibrationIntroView: View {
    let state: AppState

    var body: some View {
        let settings = state.settings
        let steps = CalibrationStep.plan(for: settings)
        VStack(alignment: .leading, spacing: Design.Space.xl) {
            hero(settings: settings, steps: steps)
            if !steps.isEmpty {
                SettingsGroup(
                    title: "Steps",
                    footer: "While it runs, gestures do nothing and this window stays in front. Nothing changes until you apply the result."
                ) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        StepRow(number: index + 1, step: step, settings: settings)
                    }
                }
            }
        }
    }

    private var surface: Surface { state.health.trackpad?.surface ?? .macBookPro14 }

    private func hero(settings: EdgewiseSettings, steps: [CalibrationStep]) -> some View {
        HStack(alignment: .center, spacing: Design.Space.xl) {
            VStack(alignment: .leading, spacing: Design.Space.l) {
                VStack(alignment: .leading, spacing: Design.Space.xs + 2) {
                    Text("Fit Edgewise to your hand").font(.system(size: 17, weight: .semibold))
                    Text("Make each gesture a few times, then use the pointer and keyboard as usual. Edgewise replays every touch and suggests settings that catch more of your gestures and fewer accidents.")
                        .font(Design.Typeface.rowTitle)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: Design.Space.l) {
                    Label(duration(steps), systemImage: "clock")
                    Label(
                        lastCalibrated(settings.calibratedAt),
                        systemImage: settings.calibratedAt == nil ? "circle.dashed" : "checkmark.circle")
                }
                .font(Design.Typeface.caption)
                .foregroundStyle(.secondary)
                .labelStyle(TightLabelStyle())
                Button {
                    state.actions?.calibration(.start)
                } label: {
                    Label("Start calibration", systemImage: "play.fill")
                        .padding(.horizontal, Design.Space.xs)
                }
                .labelStyle(.titleAndIcon)
                .glassButton(prominent: true)
                .controlSize(.large)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            TrackpadDrawing(settings: settings, surface: surface, style: .live)
                .frame(width: 250)
                .padding(.trailing, Design.Space.xs)
                .accessibilityHidden(true)
        }
        .padding(Design.Space.xl)
        .groupSurface(radius: Design.Radius.card)
        // The drawing's edge glow stays inside the card.
        .clipShape(RoundedRectangle(cornerRadius: Design.Radius.card, style: .continuous))
    }

    private func duration(_ steps: [CalibrationStep]) -> String {
        let minutes = CalibrationWords.minutes(steps)
        return minutes == 1 ? "About a minute" : "About \(minutes) minutes"
    }

    private func lastCalibrated(_ date: Date?) -> String {
        guard let date else { return "Not calibrated yet" }
        return "Last calibrated " + date.formatted(.relative(presentation: .named))
    }
}

/// One step of the plan: its number, what it does in its zone's colour, and how many tries or seconds it takes.
private struct StepRow: View {
    let number: Int
    let step: CalibrationStep
    let settings: EdgewiseSettings

    var body: some View {
        let category = CalibrationWords.category(step, settings: settings)
        HStack(spacing: Design.Space.m) {
            Text("\(number)")
                .font(Design.Typeface.captionStrong.monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 14, alignment: .trailing)
            IconTile(symbol: CalibrationWords.symbol(step, settings: settings), tint: category.tint, size: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(step.title).font(Design.Typeface.rowTitle)
                Text(CalibrationWords.summary(step))
                    .font(Design.Typeface.rowDetail)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Design.Space.m)
            if let amount = CalibrationWords.amount(step, settings: settings) {
                Text(amount)
                    .font(Design.Typeface.readout)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 52, alignment: .trailing)
            }
        }
        .padding(.horizontal, Design.Space.m)
        .padding(.vertical, Design.Space.s)
        .accessibilityElement(children: .combine)
    }
}
