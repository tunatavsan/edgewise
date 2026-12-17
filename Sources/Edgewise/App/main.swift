import AppKit
import EdgewiseCore

// Each command-line flag runs a tool and exits; none of them checks for a running Edgewise, shows a window, or acts.
// With no flag Edgewise starts, opens its window, and keeps running in the background once the window is closed.
// An unknown double-dash option prints the list and exits, so a mistyped tool never starts the app.
if let problem = CommandLineOptions.check(CommandLine.arguments.dropFirst()) {
    print(problem)
    exit(problem.hasPrefix("usage") ? 0 : 2)
}
if CommandLine.arguments.contains("--release") { Pointer.runRelease() }
if CommandLine.arguments.contains("--devices") { Devices.run(); exit(0) }
if CommandLine.arguments.contains(where: { $0.hasPrefix("--now-playing") }) { MediaProbe.run(); exit(0) }
if CommandLine.arguments.contains("--window") { WindowProbe.run(); exit(0) }
if CommandLine.arguments.contains("--outputs") { OutputsProbe.run(); exit(0) }
if CommandLine.arguments.contains("--levels") { LevelProbe.run(); exit(0) }
if let flag = CommandLine.arguments.first(where: { $0.hasPrefix("--snapshot-ui=") }) { UISnapshot.render(to: URL(fileURLWithPath: String(flag.dropFirst("--snapshot-ui=".count)))); exit(0) }
if let flag = CommandLine.arguments.first(where: { $0.hasPrefix("--snapshot-hud=") }) { HUDSnapshot.render(to: URL(fileURLWithPath: String(flag.dropFirst("--snapshot-hud=".count)))); exit(0) }
if let flag = CommandLine.arguments.first(where: { $0.hasPrefix("--calibration-feed=") }) { CalibrationFeed.run(path: String(flag.dropFirst("--calibration-feed=".count))); exit(0) }
if CommandLine.arguments.contains("--selftest") { SelfTest.run(); exit(0) }
if CommandLine.arguments.contains("--diagnose") { Diagnose.run(); exit(0) }
if CommandLine.arguments.contains("--preview-hud") { HUDPreviewRun.run() }

// A second copy would act on every gesture twice; it leaves before touching the pointer or opening a window.
if AppDelegate.anotherInstanceIsRunning() { exit(0) }
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
withExtendedLifetime(delegate) { app.run() }
