import SwiftUI

/// Calibration. A placeholder until the calibration feature fills this page.
struct CalibrationPage: View {
    let state: AppState

    var body: some View {
        SettingsPage(title: "Calibration", subtitle: "Tune the edges to your own hand.") {
            VStack(spacing: Design.Space.m) {
                IconTile(symbol: "scope", tint: MainPage.calibration.tint, size: 48)
                Text("Not ready yet").font(Design.Typeface.groupTitle)
                Text("Calibration will record a few slides, taps and some typing, then suggest settings that fit how you touch the trackpad.")
                    .font(Design.Typeface.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Design.Space.xxxl)
            .groupSurface()
        }
    }
}
