import AppKit
import EdgewiseCore

/// `--devices`: what Edgewise can see and do on this Mac. Read-only: nothing is started, actuated, sent or opened.
enum Devices {
    @MainActor static func run() {
        let framework = Multitouch.shared
        let records = TrackpadRecord.all()

        print("Trackpads (IOKit AppleMultitouchDevice)")
        if records.isEmpty { print("  none") }
        for record in records {
            let size = record.surface
            print(
                "  \(record.displayName): \(format(size.widthMillimetres)) x \(format(size.heightMillimetres)) mm"
                    + "  built-in \(record.isBuiltIn ? "yes" : "no")  virtual \(record.isVirtual ? "yes (ignored)" : "no")"
                    + "  family \(record.family)  transport \(record.transport.isEmpty ? "?" : record.transport)"
                    + "  multitouch id \(record.multitouchID)")
        }

        print("Framework devices")
        var chosen: TrackpadDevice?
        if framework.inputAvailable, let list = framework.createList?()?.takeRetainedValue() {
            let devices = TrackpadCatalog.devices(in: list, records: records)
            print("  \(CFArrayGetCount(list)) listed, \(devices.count) usable")
            for device in devices {
                let how = device.frameworkID != 0 ? "matched by multitouch id" : "matched by family and size"
                print("  usable: \(device.record.displayName) (\(how))")
            }
            chosen = devices.first
            print("  Edgewise would read: \(chosen?.record.displayName ?? "nothing")")
        } else {
            print("  the framework is not available")
        }

        print("Haptic actuator")
        if let id = (chosen?.record ?? TrackpadRecord.preferred(from: records))?.multitouchID {
            let ok = TrackpadHaptics.canCreateActuator(multitouchID: id)
            print("  actuator for multitouch id \(id): \(ok ? "can be created" : "cannot be created")")
        } else {
            print("  no trackpad to drive")
        }

        let granted = Permissions.isAccessibilityGranted
        print("Accessibility: \(granted ? "granted" : "not granted")")

        print("Private symbols")
        for symbol in framework.symbols {
            print("  \(symbol.resolved ? "ok     " : "missing") \(symbol.name)\(symbol.required ? "" : " (optional)")")
        }
        print("  \(SystemActionRoute.coreDockResolved ? "ok     " : "missing") CoreDockSendNotification")
        print("  \(SystemActionRoute.lockSymbolResolved ? "ok     " : "missing") SACLockScreenImmediate")

        print("System actions (the method each would use; none was run)")
        let actions: [(String, Action)] = [
            ("Mission Control", .missionControl), ("App Exposé", .appExpose), ("Show Desktop", .showDesktop),
            ("Apps", .launchpad), ("Lock Screen", .lockScreen), ("Screenshot", .screenshot),
            ("Screenshot of an area", .screenshotArea), ("Area to the clipboard", .screenshotAreaToClipboard),
            ("Spotlight", .spotlight), ("Notification Center", .notificationCenter),
            ("Emoji & Symbols", .emojiAndSymbols), ("Sleep display", .sleepDisplay),
            ("Previous Space", .previousSpace), ("Next Space", .nextSpace),
            ("Fill or center window", .fillOrCenterWindow), ("Minimize window", .minimizeWindow),
            ("Full screen", .toggleFullScreen), ("Close window", .closeWindow), ("Hide app", .hideApp),
            ("Next display", .moveToNextDisplay),
            ("Open app", .openApp(bundleID: "com.example.app")), ("Run a shortcut", .runShortcut(name: "Example")),
            ("Keyboard shortcut", .keyboardShortcut(KeyCombo(keyCode: 48, modifiers: 0, display: "a shortcut"))),
        ]
        for (title, action) in actions { print("  \(title): \(SystemActionRoute.resolve(action).summary)") }
        print("  Top-edge tabs: send Control-Tab or Control-Shift-Tab (\(granted ? "allowed" : "needs Accessibility"))")
        print("  Top-edge app switcher: running apps, most recent first, activated through Launch Services (no permission)")
        print("Open at login: \(LoginItem.isEnabled ? "on" : "off")")
    }

    private static func format(_ value: Double) -> String { String(format: "%.1f", value) }
}
