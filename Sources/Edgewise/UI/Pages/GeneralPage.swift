import AppKit
import EdgewiseCore
import SwiftUI

/// Edgewise itself: on and off, login, permissions, health and where it comes from.
struct GeneralPage: View {
    @Bindable var state: AppState

    var body: some View {
        SettingsPage(title: "General", subtitle: "Startup, permissions and how Edgewise is doing.") {
            SettingsGroup(title: "Edgewise") {
                SettingsRow(title: "Edgewise is on", detail: "Off leaves the trackpad and the keyboard to macOS.") {
                    Toggle("", isOn: $state.settings.enabled).toggleStyle(.switch).labelsHidden()
                }
                SettingsRow(title: "Open at login") {
                    Toggle(
                        "",
                        isOn: Binding(get: { state.launchAtLogin }, set: { state.actions?.setLaunchAtLogin($0) })
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                }
            }

            SettingsGroup(
                title: "Permissions",
                footer: "Accessibility lets Edgewise handle the keyboard's volume and brightness keys, take back the click macOS makes of a bottom-strip tap, and press keyboard shortcuts."
            ) {
                SettingsRow(title: "Accessibility") {
                    HStack(spacing: Design.Space.m) {
                        StatusLabel(
                            kind: state.health.accessibility ? .good : .caution,
                            text: state.health.accessibility ? "Granted" : "Not granted")
                        if !state.health.accessibility {
                            Button("Grant Access…") { state.actions?.requestAccessibility() }
                                .controlSize(.small)
                        }
                        Button("Open Settings") { state.actions?.openAccessibilitySettings() }
                            .controlSize(.small)
                    }
                }
            }

            SettingsGroup(title: "Health") {
                SettingsRow(title: "Trackpad", detail: trackpadDetail) {
                    StatusLabel(
                        kind: state.health.trackpad == nil ? .problem : .good,
                        text: state.health.trackpad == nil ? "Not found" : "Connected")
                }
                SettingsRow(title: "Touch input", detail: "Raw touches from the trackpad, about 125 times a second.") {
                    StatusLabel(
                        kind: state.health.touchesAvailable ? .good : .problem,
                        text: state.health.touchesAvailable ? "Working" : "Unavailable")
                }
                SettingsRow(title: "Now playing", detail: "Reads what any app plays, for the song card and skips.") {
                    StatusLabel(
                        kind: state.health.mediaReader ? .good : .caution,
                        text: state.health.mediaReader ? "Reading" : "Not running")
                }
                if let problem = state.health.problem {
                    SettingsRow(title: "Problem", detail: problem) {
                        StatusLabel(kind: .caution, text: "Needs attention")
                    }
                }
                SettingsRow(title: "Restart", detail: "Attaches the trackpad and the keyboard again, as at launch.") {
                    Button("Restart Edgewise") { state.actions?.restart() }
                        .controlSize(.small)
                }
            }

            SettingsGroup(title: "Diagnostics") {
                GroupContent {
                    VStack(alignment: .leading, spacing: Design.Space.s) {
                        Text("Every gesture and every touch Edgewise ignored is logged with the reason. To see why a touch did not act, run this in Terminal:")
                            .font(Design.Typeface.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(diagnoseCommand)
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(.horizontal, Design.Space.s)
                            .padding(.vertical, Design.Space.xs + 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous).fill(Palette.track))
                    }
                }
            }

            AboutBlock()
        }
    }

    private var trackpadDetail: String? {
        guard let pad = state.health.trackpad else { return "Connect a trackpad, then restart Edgewise." }
        return "\(pad.name), \(Format.size(pad.surface))\(pad.isBuiltIn ? ", built in" : "")"
    }

    private var diagnoseCommand: String {
        let path = Bundle.main.bundleURL.pathExtension == "app"
            ? Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/Edgewise").path.replacingOccurrences(
                of: NSHomeDirectory(), with: "~")
            : "Edgewise"
        return "\(path) --diagnose"
    }
}

/// The app's name, version, licence and source.
private struct AboutBlock: View {
    var body: some View {
        HStack(spacing: Design.Space.l) {
            AppIconView(size: 64)
            VStack(alignment: .leading, spacing: 3) {
                Text("Edgewise").font(.system(size: 17, weight: .semibold))
                Text("Version \(AboutInfo.version)").font(Design.Typeface.caption).foregroundStyle(.secondary)
                Text("Free and open source under the MIT License.")
                    .font(Design.Typeface.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: Design.Space.m) {
                    Link("Source code", destination: AboutInfo.repository)
                    Link("Licence", destination: AboutInfo.licence)
                }
                .font(Design.Typeface.caption)
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(Design.Space.l)
        .groupSurface()
    }
}

enum AboutInfo {
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String
        let build = info?["CFBundleVersion"] as? String
        switch (short, build) {
        case (let short?, let build?): return "\(short) (\(build))"
        case (let short?, nil): return short
        default: return "development build"
        }
    }

    /// Placeholder until the public repository exists.
    static let repository = URL(string: "https://github.com/tunatavsan/edgewise")!
    static let licence = URL(string: "https://opensource.org/license/mit")!
}

/// The app icon: the bundle's own when Edgewise runs as an app, else the one in Resources/ next to the sources.
struct AppIconView: View {
    let size: CGFloat

    var body: some View {
        Group {
            if let image = AppIconImage.image {
                Image(nsImage: image).resizable()
            } else {
                IconTile(symbol: "rectangle.and.hand.point.up.left.filled", tint: MainPage.overview.tint, size: size * 0.82)
            }
        }
        .frame(width: size, height: size)
    }
}

@MainActor enum AppIconImage {
    static let image: NSImage? = {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"), let image = NSImage(contentsOf: url) {
            return image
        }
        let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/AppIcon.icns")
        return NSImage(contentsOf: local)
    }()
}
