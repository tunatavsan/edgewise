import AppKit
import EdgewiseCore

/// `--preview-hud`: plays the Settings preview on screen in a process of its own and prints how each motion ran
/// (frames, median and worst frame interval), so the HUD's frame rate can be checked without a finger on the
/// trackpad. Only the HUD shows, click-through and never key: no touches are read, no media command is sent, and no
/// level, window, output or setting changes.
@MainActor enum HUDPreviewRun {
    /// One pass of the preview; it plays twice, because the first pass also pays for building each view once.
    static let seconds = 14.0

    static func run() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let defaults = UserDefaults.standard
        let settings = Settings.load(
            current: defaults.data(forKey: Settings.storageKey), legacy: defaults.data(forKey: Settings.legacyStorageKey))
        let rates = NSScreen.screens.map { "\($0.localizedName) \($0.maximumFramesPerSecond) Hz" }
        print("preview-hud: playing the HUD preview twice, \(Int(2 * seconds)) s; nothing is changed")
        print("screens: \(rates.joined(separator: ", "))")
        let hud = HUDController(frameLog: true) { print("  \($0)") }
        hud.configure(settings.appearance)
        // The app warms the HUD up at launch, long before the first gesture; so does this, before it plays.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            MainActor.assumeIsolated {
                print("first pass:")
                HUDPreview.play { hud.apply($0) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + seconds) {
            MainActor.assumeIsolated {
                print("second pass:")
                HUDPreview.play { hud.apply($0) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + 2 * seconds) {
            MainActor.assumeIsolated {
                withExtendedLifetime(hud) {}
                print("preview-hud: done")
                exit(0)
            }
        }
        app.run()
    }
}
