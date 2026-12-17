import AppKit
import CoreAudio
import Foundation
import EdgewiseCore

/// `Edgewise --window`: what window placement would act on, and where each layout would put it. Read-only: nothing is
/// moved.
enum WindowProbe {
    @MainActor static func run() {
        print("Edgewise window probe (read-only; nothing is moved)")
        let report = WindowPlacer.inspect()
        print("Accessibility: \(report.accessibilityGranted ? "granted" : "not granted")")
        print("frontmost app: \(report.appName ?? "none")")
        if let frame = report.accessibilityFrame { print("window, Accessibility coordinates: \(describe(frame))") }
        if let frame = report.appKitFrame { print("window, AppKit coordinates:        \(describe(frame))") }
        if report.fullScreen { print("window is full screen") }
        if let primary = report.primaryFrame { print("primary display: \(describe(primary))") }
        if let screen = report.screenFrame { print("screen holding the window: \(describe(screen))") }
        if let visible = report.screenVisibleFrame { print("  visible frame: \(describe(visible))") }
        let names = ["left half", "fill", "right half"]
        for (name, target) in zip(names, report.targets) {
            var line = "target \(name): \(describe(target))"
            if let primary = report.primaryFrame {
                line += "  (Accessibility \(describe(PlacementGeometry.accessibilityRect(fromAppKit: target, primary: primary))))"
            }
            print(line)
        }
        if let failure = report.failure { print("placement would say: \(failure)") }
    }

    private static func describe(_ rect: CGRect) -> String {
        "x \(Int(rect.minX)), y \(Int(rect.minY)), \(Int(rect.width)) x \(Int(rect.height))"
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
