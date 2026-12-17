import AppKit
import KenarCore

// The v2 skeleton: modules are being rebuilt behind the contracts in Seams/. The engine wires them together.
if CommandLine.arguments.contains("--release") { Pointer.runRelease() }
if CommandLine.arguments.contains("--devices") { Devices.run(); exit(0) }
if CommandLine.arguments.contains(where: { $0.hasPrefix("--now-playing") }) { MediaProbe.run(); exit(0) }
if CommandLine.arguments.contains("--levels") { LevelProbe.run(); exit(0) }
if let flag = CommandLine.arguments.first(where: { $0.hasPrefix("--snapshot-ui=") }) { UISnapshot.render(to: URL(fileURLWithPath: String(flag.dropFirst("--snapshot-ui=".count)))); exit(0) }
if let flag = CommandLine.arguments.first(where: { $0.hasPrefix("--snapshot-hud=") }) { HUDSnapshot.render(to: URL(fileURLWithPath: String(flag.dropFirst("--snapshot-hud=".count)))); exit(0) }
if let flag = CommandLine.arguments.first(where: { $0.hasPrefix("--calibration-feed=") }) { CalibrationFeed.run(path: String(flag.dropFirst("--calibration-feed=".count))); exit(0) }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.run()
