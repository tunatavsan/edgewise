import AppKit
import KenarCore

// The v2 skeleton: modules are being rebuilt behind the contracts in Seams/. The engine wires them together.
if let flag = CommandLine.arguments.first(where: { $0.hasPrefix("--snapshot-ui=") }) { UISnapshot.render(to: URL(fileURLWithPath: String(flag.dropFirst("--snapshot-ui=".count)))); exit(0) }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.run()
