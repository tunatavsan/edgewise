import CoreAudio
import Foundation
import EdgewiseCore

/// `Edgewise --levels`: prints what the outputs report, changing nothing. Read-only.
enum LevelProbe {
    static func run() {
        print("Edgewise levels probe (read-only)")

        let audio = AudioOutput()
        if let output = audio.snapshot() {
            print("output device: \(output.name)")
            print("  id \(output.device), \(output.builtIn ? "built-in" : "external"), headphones \(output.headphones)")
            print("  volume \(percent(output.volume)), muted \(output.muted)")
            print("  volume settable \(output.settable), mute settable \(output.canMute)")
        } else {
            print("output device: none")
        }

        let display = DisplayBrightness()
        display.refreshNow(screen: ScreenSample.takeBlocking())
        let panel = display.snapshot()
        if let id = panel.display {
            print("built-in display: id \(id), settable \(panel.settable)")
            print("  brightness \(panel.level.map(percent) ?? "unknown")")
            if let white = panel.whiteNits {
                print("  white \(Int(white.rounded())) nits (shown as \(Int(NitsReadout.rounded(white))))")
            } else {
                print("  white: unknown")
            }
            if let live = DisplayBrightness.liveNits() {
                print("  backlight \(Int(live.current.rounded())) nits, system cap \(live.cap.map { String(Int($0.rounded())) } ?? "unknown")")
            }
            print(String(format: "  headroom now %.2f, at most %.2f", panel.screen.headroom, panel.screen.potentialHeadroom))
        } else {
            print("built-in display: not active")
        }

        print("boost possible: \(panel.boostPossible ? "yes" : "no")")
        if panel.boostPossible {
            let thermal = ProcessInfo.processInfo.thermalState
            let hot = thermal.rawValue >= ProcessInfo.ThermalState.serious.rawValue
            let low = BoostOutput.batteryBelow(FeelSettings().boostMinimumBattery)
            print("  right now: \(hot ? "refused, too warm" : low ? "refused, battery low" : "allowed")")
        }
    }

    private static func percent(_ value: Double) -> String { String(format: "%.1f %%", value * 100) }
}
