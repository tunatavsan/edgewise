import AppKit
import EdgewiseCore

/// Actions that do nothing but remember what was asked: for snapshots, previews and trying the UI without the engine.
@MainActor final class PreviewActions: AppActions {
    private(set) var calls: [String] = []

    func settingsChanged() { calls.append("settingsChanged") }
    func requestAccessibility() { calls.append("requestAccessibility") }
    func openAccessibilitySettings() { calls.append("openAccessibilitySettings") }
    func setLaunchAtLogin(_ on: Bool) { calls.append("setLaunchAtLogin(\(on))") }
    func playHaptic(_ haptic: Haptic) { calls.append("playHaptic(\(haptic))") }
    func perform(_ action: Action) { calls.append("perform(\(action.title))") }
    func previewHUD(_ update: HUDUpdate) { calls.append("previewHUD") }
    func calibration(_ command: CalibrationCommand) { calls.append("calibration(\(command))") }
    func restart() { calls.append("restart") }
    func openMainWindow() { calls.append("openMainWindow") }
    func quit() { calls.append("quit") }
}

/// Invented sample states for snapshots: no data from this Mac, no song from anyone's library.
@MainActor enum UIFixtures {
    enum Variant {
        /// Everything works and a song plays.
        case standard
        /// Accessibility is missing and nothing plays.
        case problem
        /// Edgewise is switched off.
        case off
    }

    static func state(_ variant: Variant, actions: PreviewActions) -> AppState {
        // Defaults that keep nothing: fixtures change settings (a zone's size, the switch) and must never save them.
        let state = AppState(defaults: ScratchDefaults(suiteName: "com.tavsan.edgewise.ui-fixture") ?? ScratchDefaults())
        state.actions = actions
        state.settings.calibratedAt = Date().addingTimeInterval(-3 * 86_400)
        state.settings.enabled = variant != .off
        state.health = EngineHealth(
            trackpad: TrackpadInfo(name: "Built-in Trackpad", surface: .macBookPro14, multitouchID: 0, isBuiltIn: true),
            touchesAvailable: true, accessibility: variant != .problem, mediaReader: true,
            problem: variant == .problem ? "Accessibility is off" : nil)
        state.levels = LevelReadout(
            volume: 0.62, muted: false, output: "MacBook Pro Speakers", brightness: 0.71, nits: 350, boostOn: false)
        state.launchAtLogin = true
        guard variant != .problem else { return state }
        state.nowPlaying = NowPlaying(
            bundleID: "com.apple.Music", title: "Glass Harbour", artist: "The Quiet Engines", album: "Low Tide Hours",
            duration: 247, elapsed: 96, timestamp: Date(), rate: 1, artwork: artwork(), artworkID: "fixture-cover")
        return state
    }

    // MARK: Touches

    /// A finger sliding up an edge (claimed), about 120 ms of frames.
    static func slide(_ edge: Edge) -> [LiveTouches.Snapshot] {
        (0..<15).map { frame in
            let t = Double(frame) / 14
            let x = edge == .left ? 0.045 : 0.955
            let slide = Contact(id: 2, x: x, y: 0.38 + 0.2 * t, size: 0.82, fingerID: 2)
            return LiveTouches.Snapshot(contacts: [slide], claimedID: 2, time: 1000 + Double(frame) * 8)
        }
    }

    /// A finger resting on a point, claimed or not.
    static func rest(at point: CGPoint, claimed: Bool = true) -> [LiveTouches.Snapshot] {
        (0..<6).map { frame in
            let contact = Contact(id: 4, x: point.x, y: point.y + Double(frame) * 0.001, size: 0.72, fingerID: 2)
            return LiveTouches.Snapshot(contacts: [contact], claimedID: claimed ? 4 : nil, time: 2000 + Double(frame) * 8)
        }
    }

    /// A quick flick to the right in the bottom strip, where the taps land too.
    static func flick() -> [LiveTouches.Snapshot] {
        (0..<10).map { frame in
            let t = Double(frame) / 9
            let contact = Contact(id: 5, x: 0.38 + 0.22 * t, y: 0.075, size: 0.7, fingerID: 2)
            return LiveTouches.Snapshot(contacts: [contact], claimedID: 5, time: 3000 + Double(frame) * 8)
        }
    }

    /// Two fingers scrolling down the middle of the pad.
    static func scroll() -> [LiveTouches.Snapshot] {
        (0..<15).map { frame in
            let t = Double(frame) / 14
            let left = Contact(id: 6, x: 0.44, y: 0.62 - 0.12 * t, size: 0.78, fingerID: 2)
            let right = Contact(id: 7, x: 0.56, y: 0.64 - 0.12 * t, size: 0.8, fingerID: 3)
            return LiveTouches.Snapshot(contacts: [left, right], time: 3000 + Double(frame) * 8)
        }
    }

    /// Two palms resting at the bottom corners while typing.
    static func palms() -> [LiveTouches.Snapshot] {
        (0..<4).map { frame in
            let left = Contact(id: 8, x: 0.1, y: 0.09, size: 1.7, fingerID: 7, elongation: 1.9)
            let right = Contact(id: 9, x: 0.9, y: 0.11, size: 1.6, fingerID: 7, elongation: 1.8)
            return LiveTouches.Snapshot(contacts: [left, right], time: 4000 + Double(frame) * 8)
        }
    }

    // MARK: Artwork

    /// An abstract cover drawn in code.
    static func artwork() -> Data? {
        let size = 256
        guard
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let rect = NSRect(x: 0, y: 0, width: size, height: size)
        NSGradient(colors: [NSColor(hex: 0x0E3B5C), NSColor(hex: 0x1C6E8C), NSColor(hex: 0xF29E6D)])?
            .draw(in: rect, angle: 90)
        for index in 0..<6 {
            let radius = CGFloat(30 + index * 22)
            let circle = NSBezierPath(
                ovalIn: NSRect(x: 128 - radius, y: 70 - radius, width: radius * 2, height: radius * 2))
            NSColor(white: 1, alpha: 0.16 - CGFloat(index) * 0.022).setStroke()
            circle.lineWidth = 3
            circle.stroke()
        }
        NSColor(hex: 0xFFD8A8).setFill()
        NSBezierPath(ovalIn: NSRect(x: 104, y: 46, width: 48, height: 48)).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
