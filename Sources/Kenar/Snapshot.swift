import AppKit
import KenarCore
import SwiftUI

/// Renders every page of the main window and the HUD to PNG files without putting a window on screen, for
/// checking the layout and for documentation. `Kenar --snapshot=<directory>`.
@MainActor enum Snapshot {
    static func run(into directory: URL) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        Pointer.installSafetyNet()
        let model = AppModel()
        // Recording mode first: the engine runs only to report its status and never changes a level.
        model.engine.setMode(.recording)
        model.engine.apply(model.settings)
        model.restart()
        SnapshotMode.flatGlass = true
        let navigation = Navigation()
        for page in MainView.Page.allCases {
            navigation.page = page
            render(
                MainView(model: model, navigation: navigation).background(Color(nsColor: .windowBackgroundColor)),
                size: MainView.size,
                   to: directory.appendingPathComponent("page-\(page.rawValue).png"))
        }
        for (name, preview) in [("calibration-step", 1), ("calibration-results", 2), ("calibration-top", 3)] {
            SnapshotMode.calibrationPreview = preview
            navigation.page = .calibration
            render(
                MainView(model: model, navigation: navigation).background(Color(nsColor: .windowBackgroundColor)),
                size: MainView.size, to: directory.appendingPathComponent("page-\(name).png"))
        }
        SnapshotMode.calibrationPreview = 0
        render(
            MenuPanelView(model: model, open: { _ in }, dismiss: {}).background(Color(nsColor: .windowBackgroundColor)),
            size: CGSize(width: 320, height: 420), to: directory.appendingPathComponent("menu-panel.png"))
        // The HUD's bloom is a blur, which a layer snapshot leaves out; SwiftUI's own renderer draws it.
        for sample in HUDSamples.all {
            let renderer = ImageRenderer(content: sample.view.frame(width: sample.size.width, height: sample.size.height))
            renderer.scale = 2
            guard let image = renderer.cgImage else { continue }
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: directory.appendingPathComponent("hud-\(sample.name).png"))
        }
        Engine.shared.stop()
    }

    private static func render<V: View>(_ view: V, size: CGSize, to url: URL, appearance: NSAppearance.Name = .darkAqua) {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.close()
    }
}
