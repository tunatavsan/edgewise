import AppKit
import KenarCore
import QuartzCore
import os

/// The HUD on screen: one floating island of glass that turns between a level plate, a song card, the top-edge
/// strip and a toast. The panel never takes focus or clicks, joins every Space and full-screen app, and is ordered
/// out while nothing shows. What it shows and how it moves is `HUDScene`; this class gives it a window, the glass,
/// a frame clock at the display's rate and a timer for what happens between updates.
@MainActor final class HUDController: HUDPresenting {
    private var scene = HUDScene()
    private var appearance = AppearanceSettings()
    private var panel: HUDPanel?
    private var canvas: HUDCanvas?
    private var glass: HUDGlass?
    private var link: CADisplayLink?
    private let driver = FrameDriver()
    private var timer: Timer?
    private var timerFor: Double?
    /// The last frame the display link drew, so a display gone to sleep is noticed and the timer moves time on.
    private var lastFrame = 0.0
    /// What the last drawing covered, so the next one also clears it.
    private var drawn = CGRect.null
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []
    private var reduceTransparency = false
    private var increaseContrast = false
    /// Frames drawn since the island came up, for the frame-rate note in the log.
    private var frames = (count: 0, since: 0.0)
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "kenar", category: "hud")

    init() {
        readAccessibility()
        HUDPlacement.learnBottomBars()
        driver.onFrame = { [weak self] link in self?.frame(link) }
        let workspace = NSWorkspace.shared.notificationCenter
        let display = workspace.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.accessibilityChanged() } }
        // A new Space or a change of screens can bring a replacement dock or take one away.
        let spaces = workspace.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { HUDPlacement.learnBottomBars(again: true) } }
        let screens = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                HUDPlacement.learnBottomBars(again: true)
                self?.place()
            }
        }
        observers = [(workspace, display), (workspace, spaces), (NotificationCenter.default, screens)]
    }

    isolated deinit {
        timer?.invalidate()
        link?.invalidate()
        for observer in observers { observer.center.removeObserver(observer.token) }
    }

    // MARK: HUDPresenting

    func apply(_ update: HUDUpdate) {
        let now = CACurrentMediaTime()
        let wasUp = scene.isUp
        scene.apply(update, at: now, date: Date())
        if scene.isUp, !wasUp { bringUp(at: now) }
        refresh()
    }

    func configure(_ appearance: AppearanceSettings) {
        let previous = self.appearance
        self.appearance = appearance
        scene.configure(appearance, at: CACurrentMediaTime())
        if appearance.glass != previous.glass { glass?.use(appearance.glass) }
        // A HUD that is up moves at once: the settings page previews the place it has just set.
        if appearance.position != previous.position { place() }
        refresh()
    }

    // MARK: Window

    private func makePanel() -> HUDPanel {
        let size = PanelLayout.size
        let panel = HUDPanel(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The window's own shadow would follow the whole panel; the glass casts its own around the island.
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.isExcludedFromWindowsMenu = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.appearance = NSAppearance(named: .darkAqua)
        // Level last: `isFloatingPanel` and friends reset it.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        let stage = NSView(frame: CGRect(origin: .zero, size: size))
        stage.wantsLayer = true
        let glass = HUDGlass(look: appearance.glass)
        glass.view.frame = .zero
        stage.addSubview(glass.view)
        let canvas = HUDCanvas(frame: stage.bounds)
        canvas.autoresizingMask = [.width, .height]
        canvas.paint = { [weak self] context, scale in self?.paint(in: context, scale: scale) }
        stage.addSubview(canvas)
        panel.contentView = stage

        let link = canvas.displayLink(target: driver, selector: #selector(FrameDriver.step(_:)))
        // Asked once and never changed on a running link: changing it live can wedge the rate.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.isPaused = true
        link.add(to: .main, forMode: .common)

        self.panel = panel
        self.canvas = canvas
        self.glass = glass
        self.link = link
        return panel
    }

    /// Puts the panel up on the screen under the pointer and draws its first frame in the same turn, so it never
    /// waits on screen empty for the frame clock.
    private func bringUp(at now: Double) {
        let panel = self.panel ?? makePanel()
        guard let screen = HUDPlacement.screenUnderPointer() else { return }
        panel.setFrame(HUDPlacement.frame(on: screen, position: appearance.position), display: false)
        glass?.setHidden(reduceTransparency)
        drawn = .null
        panel.orderFrontRegardless()
        frames = (0, now)
        lastFrame = now
    }

    /// Follows a change of position or of the screens while the island is up.
    private func place() {
        guard scene.isUp, let panel, let screen = panel.screen ?? HUDPlacement.screenUnderPointer() else { return }
        panel.setFrame(HUDPlacement.frame(on: screen, position: appearance.position), display: true)
    }

    private func takeDown() {
        link?.isPaused = true
        timer?.invalidate()
        timer = nil
        timerFor = nil
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        drawn = .null
        let seconds = lastFrame - frames.since
        if frames.count > 1, seconds > 0 {
            let rate = Double(frames.count) / seconds
            log.debug("hud frames: \(self.frames.count) in \(seconds, format: .fixed(precision: 2)) s, \(rate, format: .fixed(precision: 0)) per second")
        }
    }

    // MARK: Frames

    /// One frame of the display link: everything moves on to the moment this frame will be shown, its length
    /// taken from the link's own timestamps.
    private func frame(_ link: CADisplayLink) {
        let target = link.targetTimestamp
        lastFrame = CACurrentMediaTime()
        frames.count += 1
        scene.advance(to: target)
        refresh()
    }

    /// Something happens without an update (a face's time is up, the progress line moves), or the frame clock has
    /// stopped while something still moves.
    private func fire() {
        timer = nil
        timerFor = nil
        let now = CACurrentMediaTime()
        if !(scene.isMoving && now - lastFrame < HUDTiming.longestFrame) { scene.advance(to: now) }
        refresh()
    }

    /// Draws the scene as it stands, fits the glass to it, and runs the frame clock only while something moves.
    private func refresh() {
        guard scene.isUp else { return takeDown() }
        guard let canvas, let glass, let link else { return }
        let outline = scene.outline
        glass.setHidden(reduceTransparency)
        glass.fit(outline.rect, radius: outline.cornerRadius, opacity: scene.plateOpacity, at: scene.time)
        let bounds = painter(scale: canvas.window?.backingScaleFactor ?? 2).bounds
        canvas.setNeedsDisplay(drawn.union(bounds).intersection(canvas.bounds))
        drawn = bounds
        link.isPaused = !scene.isMoving
        schedule()
    }

    /// A timer for the next moment something happens without an update; while something moves, also a watchdog in
    /// case the display stops sending frames.
    private func schedule() {
        let now = CACurrentMediaTime()
        var next = scene.nextDeadline
        if scene.isMoving { next = min(next ?? .infinity, now + 0.25) }
        guard let next, next.isFinite else {
            timer?.invalidate()
            timer = nil
            timerFor = nil
            return
        }
        if let timerFor, abs(timerFor - next) < 0.002 { return }
        timer?.invalidate()
        timerFor = next
        let timer = Timer(timeInterval: max(next - now, 0.001), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.fire() }
        }
        timer.tolerance = 0.002
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func painter(scale: CGFloat) -> HUDPainter {
        HUDPainter(
            scene: scene, surface: reduceTransparency ? .solid : .glass, recipe: glass?.recipe ?? .of(appearance.glass),
            scale: scale, contrast: increaseContrast)
    }

    private func paint(in context: CGContext, scale: CGFloat) {
        painter(scale: scale).draw(in: context)
    }

    // MARK: Accessibility

    private func readAccessibility() {
        let workspace = NSWorkspace.shared
        scene.calm = workspace.accessibilityDisplayShouldReduceMotion
        reduceTransparency = workspace.accessibilityDisplayShouldReduceTransparency
        increaseContrast = workspace.accessibilityDisplayShouldIncreaseContrast
    }

    private func accessibilityChanged() {
        readAccessibility()
        guard scene.isUp else { return }
        drawn = canvas?.bounds ?? .null
        refresh()
    }
}

/// The drawing over the glass: one view the size of the panel, redrawn only where the island is.
final class HUDCanvas: NSView {
    var paint: ((CGContext, CGFloat) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(dirtyRect)
        paint?(context, window?.backingScaleFactor ?? 2)
    }
}

/// The display link's target: an Objective-C object, so the controller need not be one.
@MainActor final class FrameDriver: NSObject {
    var onFrame: ((CADisplayLink) -> Void)?

    @objc func step(_ link: CADisplayLink) {
        onFrame?(link)
    }
}

// MARK: - Place

/// Where the island stands: in the middle of the screen under the pointer, or at the bottom above the Dock and any
/// other bar along the bottom edge.
@MainActor enum HUDPlacement {
    static func screenUnderPointer() -> NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
    }

    /// The panel's frame on `screen`: centred, the island's bottom edge above whatever runs along the bottom, or the
    /// island's centre on the screen's.
    static func frame(on screen: NSScreen, position: HUDPosition) -> CGRect {
        let size = PanelLayout.size
        let x = (screen.frame.midX - size.width / 2).rounded()
        let y: CGFloat
        switch position {
        case .centre:
            y = (screen.frame.midY - size.height / 2).rounded()
        case .bottom:
            let lift = max(bottomBar(on: screen) + PanelLayout.dockGap, PanelLayout.bottomInset)
            y = (screen.frame.minY + lift).rounded() - PanelLayout.margin
        }
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// Bars seen along each display's bottom edge, and the process that owns each.
    private static var seenBars: [CGDirectDisplayID: (height: CGFloat, owner: pid_t)] = [:]

    /// How far up from the screen's bottom the system Dock or another app's bar reaches. The system counts only its
    /// own Dock in `visibleFrame`; a replacement dock is a window of another app above the normal level, on the
    /// bottom edge, at least a third of the screen wide and under 40 % of its height.
    static func bottomBar(on screen: NSScreen) -> CGFloat {
        let display = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
        let dock = screen.visibleFrame.minY - screen.frame.minY
        if let found = visibleBar(on: screen) {
            seenBars[display] = found
            return max(dock, found.height)
        }
        // A replacement dock hides over full-screen video and comes back when the pointer reaches the bottom: while
        // its app runs, its place is kept, or the island would come up under it.
        if let seen = seenBars[display] {
            if kill(seen.owner, 0) == 0 || errno == EPERM { return max(dock, seen.height) }
            seenBars[display] = nil
        }
        return dock
    }

    /// Looks along the bottom of every screen, so the first show already knows a replacement dock's place. A bar
    /// that comes back with a change of Space is caught by a second look a moment later.
    static func learnBottomBars(again: Bool = false) {
        for screen in NSScreen.screens { _ = bottomBar(on: screen) }
        guard again else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.6))
            for screen in NSScreen.screens { _ = bottomBar(on: screen) }
        }
    }

    private static func visibleBar(on screen: NSScreen) -> (height: CGFloat, owner: pid_t)? {
        guard let top = NSScreen.screens.first?.frame.maxY,
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
        else { return nil }
        let own = ProcessInfo.processInfo.processIdentifier
        var best: (height: CGFloat, owner: pid_t)?
        for window in windows {
            guard let owner = window[kCGWindowOwnerPID as String] as? pid_t, owner != own,
                (window[kCGWindowLayer as String] as? Int) ?? 0 > 0,
                (window[kCGWindowAlpha as String] as? Double) ?? 1 > 0,
                let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                let rect = CGRect(dictionaryRepresentation: bounds)
            else { continue }
            // Window bounds have their origin at the top left of the main display.
            let frame = CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
            guard abs(frame.minY - screen.frame.minY) < 4, frame.width >= screen.frame.width / 3,
                frame.height < screen.frame.height * 0.4, screen.frame.intersects(frame)
            else { continue }
            let height = frame.maxY - screen.frame.minY
            if height > best?.height ?? 0 { best = (height, owner) }
        }
        return best
    }
}
