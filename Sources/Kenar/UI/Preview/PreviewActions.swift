import AppKit
import KenarCore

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
        /// Everything works, a song plays, a finger slides up the right edge.
        case standard
        /// Accessibility is missing and nothing plays.
        case problem
    }

    /// A defaults domain nothing else uses and the fixtures never write to: `AppState` only saves when its settings
    /// change, and the fixtures do not change them.
    static let defaultsSuite = "\(Bundle.main.bundleIdentifier ?? "kenar").ui-fixture"

    static func state(_ variant: Variant, actions: PreviewActions) -> AppState {
        let state = AppState(defaults: UserDefaults(suiteName: defaultsSuite) ?? .standard)
        state.actions = actions
        state.health = EngineHealth(
            trackpad: TrackpadInfo(name: "Built-in Trackpad", surface: .macBookPro14, multitouchID: 0, isBuiltIn: true),
            touchesAvailable: true, accessibility: variant == .standard, mediaReader: true,
            problem: variant == .problem ? "Accessibility is off" : nil)
        state.levels = LevelReadout(
            volume: 0.62, muted: false, output: "MacBook Pro Speakers", brightness: 0.71, nits: 350, boostOn: false)
        state.launchAtLogin = true
        guard variant == .standard else { return state }
        state.nowPlaying = NowPlaying(
            bundleID: "com.apple.Music", title: "Glass Harbour", artist: "The Quiet Engines", album: "Low Tide Hours",
            duration: 247, elapsed: 96, timestamp: Date(), rate: 1, artwork: artwork(), artworkID: "fixture-cover")
        let now = Date()
        let log: [(TimeInterval, String, String?, String, Bool)] = [
            (900, "Top edge", "Switched to Calendar", "macwindow.on.rectangle", true),
            (720, "Ignored: palm", "Right edge · contact too large", "hand.raised", false),
            (540, "Slide on the left edge", "Brightness 350 nits", "sun.max.fill", true),
            (360, "Double-tap top-left corner", "Mission Control", "rectangle.3.group", true),
            (180, "Flick right along the bottom", "Next track", "forward.end.fill", true),
            (64, "Ignored: typing", "Left edge · 0.3 s after a key", "keyboard", false),
            (38, "Slide on the right edge", "Volume 62 %", "speaker.wave.2.fill", true),
            (7, "Tap bottom middle", "Play or pause", "playpause.fill", true),
        ]
        for (age, title, detail, symbol, accepted) in log {
            state.log(
                GestureLogEntry(
                    date: now.addingTimeInterval(-age), title: title, detail: detail, symbol: symbol, accepted: accepted))
        }
        if let last = touches().last { state.live.write(last) }
        return state
    }

    /// A finger sliding up the right edge (claimed) while another rests in the middle, about 120 ms of frames.
    static func touches() -> [LiveTouches.Snapshot] {
        (0..<15).map { frame in
            let t = Double(frame) / 14
            let slide = Contact(id: 2, x: 0.952, y: 0.40 + 0.17 * t, size: 0.82, fingerID: 2)
            let resting = Contact(id: 1, x: 0.30, y: 0.66, size: 0.74, fingerID: 3)
            return LiveTouches.Snapshot(contacts: [resting, slide], claimedID: 2, time: 1000 + Double(frame) * 8)
        }
    }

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
