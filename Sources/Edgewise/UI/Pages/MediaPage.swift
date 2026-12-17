import EdgewiseCore
import SwiftUI

/// Media control for whatever plays.
struct MediaPage: View {
    @Bindable var state: AppState
    let navigator: Navigator

    var body: some View {
        SettingsPage(
            title: "Media",
            subtitle: "Taps and flicks along the bottom control whatever is playing: Music, Spotify, a video in the browser."
        ) {
            SettingsGroup(title: "Now playing") {
                GroupContent {
                    NowPlayingCard(item: state.nowPlaying, style: .page)
                }
                SettingsRow(title: "Reader") {
                    StatusLabel(
                        kind: state.health.mediaReader ? .good : .caution,
                        text: state.health.mediaReader ? "Reading" : "Not running")
                }
            }

            SettingsGroup(title: "Skip", footer: "How far Skip back and Skip forward move, wherever they are bound.") {
                SettingsRow(title: "Skip length") {
                    Picker("", selection: $state.settings.media.skipSeconds) {
                        ForEach(MediaSettings.skipChoices, id: \.self) { Text("\(Int($0)) s").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }

            SettingsGroup(title: "Song card") {
                SettingsRow(
                    title: "Show the song card",
                    detail: "When the song changes, and after a tap or flick along the bottom."
                ) {
                    Toggle("", isOn: $state.settings.appearance.showSongCard).toggleStyle(.switch).labelsHidden()
                }
            }

            SettingsGroup(title: "Along the bottom") {
                ForEach(
                    [Trigger.bottomLeftTap, .bottomMiddleTap, .bottomRightTap, .bottomFlickLeft, .bottomFlickRight],
                    id: \.self
                ) { trigger in
                    binding(trigger)
                }
                HStack {
                    Spacer()
                    Button("Change in Gestures…") { navigator.show(.bottom(.middle)) }
                }
                .padding(.horizontal, Design.Space.m)
                .padding(.vertical, Design.Space.s)
            }
        }
    }

    private func binding(_ trigger: Trigger) -> some View {
        let action = state.settings.bindings[trigger]
        let skip = state.settings.media.skipSeconds
        let on = trigger.isFlick ? state.settings.bottom.flicks : state.settings.bottom.taps
        return SettingsRow(title: trigger.title) {
            HStack(spacing: Design.Space.s) {
                Image(systemName: on ? ActionStyle.symbol(action, skipSeconds: skip) : "minus")
                    .foregroundStyle(on ? ActionStyle.category(action).tint : Palette.neutral)
                Text(on ? ActionStyle.title(action, skipSeconds: skip) : "Off")
                    .foregroundStyle(.secondary)
            }
            .font(Design.Typeface.rowTitle)
        }
    }
}

extension Trigger {
    var isFlick: Bool { self == .bottomFlickLeft || self == .bottomFlickRight }
}
