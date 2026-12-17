import AppKit
import CoreAudio
import Foundation
import EdgewiseCore

/// `Edgewise --window`: what window placement would act on, every slot of the strip and where it would put the window,
/// and the margin in use. Read-only: nothing is moved.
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
        if let strip = report.strip {
            let step = TopSettings().stepMillimetres
            let used = ScrubMath.placementStep(step, count: strip.slots.count, start: strip.start)
            let farthest = max(strip.start, strip.slots.count - 1 - strip.start)
            print(
                "strip, left to right (\(strip.slots.count) slots, starts on \(strip.start + 1)); default step "
                    + "\(format(step)) mm, placement uses \(format(used)) mm, farthest slot at "
                    + "\(format((Double(farthest) - 0.5) * used)) mm")
            for (index, slot) in strip.slots.enumerated() {
                let layout = PlacementHUD.Layout(slot)
                let marker = index == strip.start ? "*" : " "
                var line = "\(marker) \(index + 1) \(layout.title.padding(toLength: 16, withPad: " ", startingAt: 0))"
                line += " \(describe(slot.target))"
                if let primary = report.primaryFrame {
                    let rect = PlacementGeometry.accessibilityRect(fromAppKit: slot.target, primary: primary)
                    line += "  (Accessibility \(describe(rect)))"
                }
                if slot.restores { line += "  puts back \(slot.layout.rawValue)" }
                print(line)
            }
            print("(* is where the finger begins)")
        }
        if let remembered = report.remembered {
            print("restore memory: placed with \(remembered.layout.rawValue), was \(describe(remembered.original))")
        } else {
            print("restore memory: none (it lives in the running app; this probe starts with none)")
        }
        if let failure = report.failure { print("placement would say: \(failure)") }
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
