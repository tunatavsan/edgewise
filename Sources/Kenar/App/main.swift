import AppKit
import KenarCore

// The v2 skeleton: modules are being rebuilt behind the contracts in Seams/. The engine wires them together.
if CommandLine.arguments.contains("--release") { Pointer.runRelease() }
if CommandLine.arguments.contains("--devices") { Devices.run(); exit(0) }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.run()
