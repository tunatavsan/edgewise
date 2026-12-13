import AppKit
import CoreGraphics
import KenarCore

let arguments = CommandLine.arguments.dropFirst()

if arguments.contains("--release") {
    // Safety valve: hand the pointer back whatever state a previous run left it in.
    CGAssociateMouseAndMouseCursorPosition(1)
    CGDisplayShowCursor(CGMainDisplayID())
    print("pointer released")
    exit(0)
}

if arguments.contains("--devices") {
    for record in TrackpadRecord.all() {
        print(
            "family \(record.family)  \(record.width)x\(record.height)  transport \(record.transport.isEmpty ? "?" : record.transport)  \(record.isVirtual ? "virtual, ignored" : "real")  \(record.product)"
        )
    }
    let list = TrackpadList()
    print("framework devices usable: \(list?.trackpads.count ?? 0)")
    if let device = Volume.defaultOutput() {
        print("output: \(Volume.name(device))  settable \(Volume.isSettable(device))  level \(Volume.get(device) ?? -1)")
    }
    if let display = Brightness.builtInDisplay() {
        print("built-in display: settable \(Brightness.isSettable(display))  level \(Brightness.get(display) ?? -1)")
    } else {
        print("built-in display: not active")
    }
    exit(0)
}

if arguments.contains("--selftest") {
    // Starts the engine headless for a few seconds and reports what it found; changes nothing.
    Pointer.installSafetyNet()
    Engine.shared.setMode(.recording)
    let status = Engine.shared.start()
    print("running \(status.running)  trackpad \(status.trackpad ?? "-")  haptics \(status.haptics)  problem \(status.problem ?? "-")")
    let seconds = Double(arguments.first(where: { $0.hasPrefix("--seconds=") })?.dropFirst(10) ?? "") ?? 3
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    let frames = Engine.shared.drainRecorded()
    print("frames \(frames.count)  touching \(frames.filter { !$0.contacts.isEmpty }.count)")
    Engine.shared.stop()
    exit(status.running ? 0 : 1)
}

if arguments.contains("--diagnose") {
    Diagnose.run(last: arguments.first(where: { $0.hasPrefix("--last=") }).flatMap { Int($0.dropFirst(7)) } ?? 30)
    exit(0)
}

if let path = arguments.first(where: { $0.hasPrefix("--replay=") })?.dropFirst(9) {
    Replay.run(String(path))
    exit(0)
}

if let path = arguments.first(where: { $0.hasPrefix("--snapshot=") })?.dropFirst(11) {
    MainActor.assumeIsolated { Snapshot.run(into: URL(fileURLWithPath: String(path))) }
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
