import AppKit
import KenarCore

// The v2 skeleton: modules are being rebuilt behind the contracts in Seams/. The engine wires them together.
if let flag = CommandLine.arguments.first(where: { $0.hasPrefix("--snapshot-hud=") }) { HUDSnapshot.render(to: URL(fileURLWithPath: String(flag.dropFirst("--snapshot-hud=".count)))); exit(0) }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.run()
