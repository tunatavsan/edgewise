import AppKit
import CoreAudio
import Foundation
import EdgewiseCore

/// `Edgewise --window`: what window placement would act on, its nine choices and where each would put the window, what
/// the middle would do, the margin in use, and the dead zone and reach of the gesture. Read-only: nothing is moved.
enum WindowProbe {
    @MainActor static func run() {
        print("Edgewise window probe (read-only; nothing is moved)")
        let report = WindowPlacer.inspect()
        print("Accessibility: \(report.accessibilityGranted ? "granted" : "not granted")")
        print("frontmost app: \(report.appName ?? "none")")
        if report.window != nil {
            let number = report.windowNumber.map { "number \($0)" } ?? "no number (told apart by its element)"
            print("window: \(number), role \(report.role ?? "none"), subrole \(report.subrole ?? "none")")
        }
        if let frame = report.accessibilityFrame { print("window, Accessibility coordinates: \(describe(frame))") }
        if let frame = report.appKitFrame { print("window, AppKit coordinates:        \(describe(frame))") }
        if report.minimized { print("window is minimized") }
        if report.fullScreen { print("window is full screen") }
        if let primary = report.primaryFrame { print("primary display: \(describe(primary))") }
        if let screen = report.screenFrame { print("screen holding the window: \(describe(screen))") }
        if let visible = report.screenVisibleFrame { print("  visible frame: \(describe(visible))") }
        print(report.margins.summary)
        let lookup = WindowPlacer.windowNumberResolved ? "resolved" : "missing"
        print("window number lookup (_AXUIElementGetWindow): \(lookup)")
        if let pad = report.pad {
            let words: [PlacementPad.Middle: String] = [
                .fill: "fill (the window does not fill the screen)",
                .center: "center (it fills the screen; shrink it to the middle, proportions kept: the size it had "
                    + "before Edgewise placed it, else \(Int(PlacementPad.shrinkShare * 100)) % of its size)",
            ]
            print("the middle (hold and lift without moving) would: \(words[pad.middle] ?? pad.middle.rawValue)")
            print("choices (\(pad.slots.count), in the HUD's order):")
            for (choice, slot) in zip(PlacementPad.Choice.allCases, pad.slots) {
                let layout = PlacementHUD.Layout(slot)
                var line = "  \(choice.rawValue) \(String(describing: choice).padding(toLength: 12, withPad: " ", startingAt: 0))"
                line += " \(layout.title.padding(toLength: 13, withPad: " ", startingAt: 0)) \(describe(slot.target))"
                if let primary = report.primaryFrame {
                    let rect = PlacementGeometry.accessibilityRect(fromAppKit: slot.target, primary: primary)
                    line += "  (Accessibility \(describe(rect)))"
                }
                print(line)
            }
        }
        printReach()
        if let remembered = report.remembered {
            print("restore memory: placed with \(remembered.layout.rawValue), was \(describe(remembered.original))")
        } else {
            print("restore memory: none (it lives in the running app; this probe starts with none)")
        }
        if let failure = report.failure { print("placement would say: \(failure)") }
    }

    /// The dead zone, the gain on upward travel, and how much pad lies around a finger resting in the top strip.
    private static func printReach() {
        let tuning = PlacementPad.Tuning()
        let top = TopSettings()
        let surface = Surface.macBookPro14
        print(
            "dead zone: leave at \(format(tuning.deadZoneMillimetres)) mm, back within "
                + "\(format(tuning.returnMillimetres)) mm; upward travel counts \(format(tuning.upwardGain))x; "
                + "sectors 45 degrees, kept \(format(tuning.hysteresisDegrees)) degrees past a boundary")
        print(
            "travel to leave the middle: up \(format(PlacementPad.travelToLeave(upward: true))) mm, down, left, right "
                + "\(format(PlacementPad.travelToLeave(upward: false))) mm")
        let band = top.band * surface.heightMillimetres
        print(
            "reach on a 14-inch MacBook Pro pad (\(format(surface.widthMillimetres)) x "
                + "\(format(surface.heightMillimetres)) mm), top strip \(format(band)) mm deep:")
        for depth in [3.0, band / 2, band] {
            let reach = PlacementPad.reach(x: 0.5, y: 1 - depth / surface.heightMillimetres, surface: surface)
            print(
                "  resting \(format(depth)) mm below the top edge, mid-width: up \(format(reach.up)), down "
                    + "\(format(reach.down)), left \(format(reach.left)), right \(format(reach.right)) mm")
        }
    }

    private static func describe(_ rect: CGRect) -> String {
        "x \(Int(rect.minX)), y \(Int(rect.minY)), \(Int(rect.width)) x \(Int(rect.height))"
    }

    private static func format(_ value: Double) -> String {
        String(format: "%.1f", value)
    }
}

/// `Edgewise --outputs`: every sound output with how it is classified. Read-only.
enum OutputsProbe {
    static func run() {
        print("Edgewise outputs probe (read-only; nothing is changed)")
        let current = AudioOutput.defaultOutputID
        let devices = AudioOutput.allOutputs()
        if devices.isEmpty { print("no output devices") }
        for device in devices {
            let marker = device.id == current ? "*" : " "
            print(
                "\(marker) \(device.name) | transport \(AudioOutput.text(device.transport)) | data source "
                    + "\(AudioOutput.text(device.dataSource)) | kind \(device.kind.word)"
                    + (device.hidden ? " | hidden" : "") + (device.canBeDefault ? "" : " | cannot be default")
                    + (device.listable ? "" : " | not listed"))
        }
        print("(* is the default output)")
    }
}
