import AppKit
import ApplicationServices
import EdgewiseCore

/// Every size of the HUD island, in points. The island is one dark glass surface at the bottom centre of the screen,
/// just above the Dock; each kind of feedback is a content of it, and the island takes that content's size.
enum HUDMetrics {
    // MARK: Island

    /// From the top of the Dock (or a replacement dock along the bottom) to the island's bottom edge.
    static let aboveDock: CGFloat = 14
    /// The least distance from the screen's bottom edge, for a hidden Dock.
    static let bottomMargin: CGFloat = 44
    /// The island appears where it stands, never travelling: entering it grows from this scale as the glass fades in
    /// and the content comes out of a blur; leaving it shrinks to this scale as the content blurs away. (A rise from
    /// below read as the island coming from somewhere; the owner wanted it to appear.)
    static let enterRise: CGFloat = 0
    static let enterScale = 0.97
    static let exitSink: CGFloat = 0
    static let exitScale = 0.975
    /// Entering, the content starts this far into its focus (0 blurred and small, 1 sharp).
    static let enterFocus = 0.0
    /// Content changing places: what leaves blurs by this much; what arrives comes into focus from this much.
    static let leavingBlur: CGFloat = 18
    static let arrivingBlur: CGFloat = 18
    /// Content changing places grows to full size from this.
    static let arrivingScale = 0.93

    // MARK: Level (volume, brightness)

    static let level = CGSize(width: 360, height: 60)
    /// The glyph's and the value's square boxes, each centred on one of the capsule's round ends; wide enough for
    /// "1600".
    static let levelSlot: CGFloat = 44
    /// Between each box and the caption and bar in the middle.
    static let levelGap: CGFloat = 10
    /// The caption's line over the bar, and the gap between them.
    static let captionHeight: CGFloat = 16
    static let captionGap: CGFloat = 6
    static let barHeight: CGFloat = 7
    /// The light around the fill's end, the haze under the fill (a blur radius, and how strongly it shows), and the
    /// length of the fill's pale end.
    static let tipGlow = CGSize(width: 170, height: 60)
    static let bloom: CGFloat = 9
    static let bloomStrength = 0.38
    static let tipLength: CGFloat = 34
    /// A thin mark across the bar: a headphone limit.
    static let tick = CGSize(width: 2, height: 12)
    /// A full pull past a wall widens the island this much to the right; subtle on purpose.
    static let stretchReach: CGFloat = 8

    // MARK: Song card

    static let card = CGSize(width: 376, height: 96)
    /// How strongly the cover's lava lamp shows behind the song.
    static let lavaStrength = 1.0
    /// The lava lamp's blur radius.
    static let lavaBlur: CGFloat = 24
    static let cardRadius: CGFloat = 26
    static let cardInset: CGFloat = 12
    static let cover: CGFloat = 72
    /// Concentric with the card's corner.
    static var coverRadius: CGFloat { cardRadius - cardInset }
    static let badge: CGFloat = 22
    static let badgeOverhang: CGFloat = 4
    static let textGap: CGFloat = 14
    static let cardTrailing: CGFloat = 16
    static var textWidth: CGFloat { card.width - cardInset - cover - textGap - cardTrailing }
    /// The play state at the end of the title's row.
    static let playState: CGFloat = 20
    /// Rows: the title's and the artist's centres, and the progress line's, from the card's top.
    static let titleCentre: CGFloat = 27
    static let artistCentre: CGFloat = 46
    static let progressCentre: CGFloat = 73
    static let progressHeight: CGFloat = 3
    static let ghost = CGSize(width: 2, height: 9)
    static let timeGap: CGFloat = 8
    /// The skip count, in place of the remaining time while taps come.
    static let skipHeight: CGFloat = 20
    /// A next or previous song slides this far the way the finger went; one that changed by itself rises this far.
    static let songSlide: CGFloat = 8
    static let songRise: CGFloat = 4
    /// The count's pulse at each tap: up to this share larger, and back.
    static let bump = 0.06

    // MARK: Strip (window placement, switcher)

    // Window placement: a little screen with the chosen window lit, its name under it.
    static let padScreenWidth: CGFloat = 196
    static let padInset: CGFloat = 16
    static let padLabelGap: CGFloat = 10
    static let padBottom: CGFloat = 12
    static let padRadius: CGFloat = 28
    static let padScreenRadius: CGFloat = 12
    static let padWindowRadius: CGFloat = 6
    /// The lit window keeps this far inside the little screen's edge.
    static let padGap: CGFloat = 6
    /// The finger's light.
    static let padDot: CGFloat = 14
    static let stripHeight: CGFloat = 82
    static let stripRadius: CGFloat = 24
    static let stripPadding: CGFloat = 16
    static let stripMinWidth: CGFloat = 200
    /// The slots' row and the label: their centres from the island's top.
    static let slotCentre: CGFloat = 31
    static let labelCentre: CGFloat = 64
    /// Window placement: one slot per layout, with a screen in miniature.
    static let slot = CGSize(width: 42, height: 34)
    static let slotPitch: CGFloat = 46
    static let slotRadius: CGFloat = 10
    static let miniWidth: CGFloat = 34
    static let miniRadius: CGFloat = 3.5
    /// The switcher: one tile per item, at most `tilesInView` in view.
    static let tile = CGSize(width: 44, height: 44)
    static let tilePitch: CGFloat = 48
    static let tileIcon: CGFloat = 34
    static let tilesInView = 9
    /// The highlight leans this share of a step toward where the finger heads; the outline a little less.
    static let highlightLean = 0.35
    static let outlineLean = 0.2
    /// Where the window will land, drawn on the screen itself.
    static let outlineInset: CGFloat = 6
    static let outlineRadius: CGFloat = 14

    // MARK: Toast

    static let toastHeight: CGFloat = 44
    static let toastDetailHeight: CGFloat = 56
    static let toastLeading: CGFloat = 16
    static let toastTrailing: CGFloat = 20
    static let toastGlyph: CGFloat = 20
    static let toastGap: CGFloat = 9
    static let toastMinWidth: CGFloat = 120
    static let toastMaxWidth: CGFloat = 420
}

/// One screen as the HUD lays itself out on it, in the panel's own coordinates (top left origin, y down).
struct HUDScreen: Equatable {
    /// The screen's frame in AppKit's global coordinates (origin at the bottom left of the primary display).
    var frame: CGRect
    /// The part free of the menu bar and the Dock, same coordinates.
    var visible: CGRect
    /// How far the Dock, or a bar of another app along the bottom, reaches up from the screen's bottom edge.
    var dock: CGFloat

    var size: CGSize { frame.size }

    /// The island's bottom edge, from the top: a small gap above the Dock, or a margin above a hidden one.
    var islandBottom: CGFloat {
        size.height - max(dock + HUDMetrics.aboveDock, HUDMetrics.bottomMargin)
    }

    /// The island's horizontal centre: the screen's.
    var islandCentre: CGFloat { (size.width / 2).rounded() }

    /// A rectangle in global AppKit coordinates, in the panel's.
    func local(_ global: CGRect) -> CGRect {
        CGRect(x: global.minX - frame.minX, y: frame.maxY - global.maxY, width: global.width, height: global.height)
    }

    /// The layout of a screen 1512 × 982 points with a 37 pt menu bar and a 77 pt Dock; used by snapshots and as a
    /// fallback.
    static let sample = HUDScreen(
        frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visible: CGRect(x: 0, y: 77, width: 1512, height: 868),
        dock: 77)

    /// `screen` as it is now. `bottomBar` is how far a replacement dock reaches up from the bottom, when one is seen.
    @MainActor static func of(_ screen: NSScreen, bottomBar: CGFloat = 0) -> HUDScreen {
        let frame = screen.frame
        let visible = screen.visibleFrame
        return HUDScreen(frame: frame, visible: visible, dock: max(visible.minY - frame.minY, bottomBar))
    }
}

// MARK: - Replacement docks

/// The Dock counts in `visibleFrame`; an app that replaces it (a window of another app above the normal level, along
/// the bottom edge or floating just above it, at least a third of the screen wide and under 40 % of its height) does
/// not. The island must still stand above it while it shows, and sit low while it is hidden, so the HUD reads it when
/// the island comes up and keeps reading it while the island stands. Window bounds need no permission.
@MainActor enum BottomBar {
    private static var seen: [CGDirectDisplayID: CGFloat] = [:]
    /// Screens with a read under way, so reads never pile up.
    private static var reading: Set<CGDirectDisplayID> = []
    /// The smallest height Magic Dock's window has had: its size while the dock is hidden.
    private static var magicRest: CGFloat = 0

    /// The last height seen on `screen`: how far a bar of another app reaches up from its bottom edge; 0 when there
    /// is none.
    static func known(on screen: NSScreen) -> CGFloat { seen[number(of: screen)] ?? 0 }

    /// Reads `screen`'s bar off the main thread and hands the height to `done` on it. A replacement dock shows and
    /// hides with the pointer, so the HUD reads it as the island comes up and again while it stands. Reading the window
    /// list is a round trip to the window server: well under a millisecond on a quiet machine, but tens of
    /// milliseconds while it composites (measured in the HUD's preview), so never on the main thread.
    static func read(_ screen: NSScreen, done: @escaping @MainActor (CGFloat) -> Void) {
        let display = number(of: screen)
        guard !reading.contains(display), let place = place(of: screen) else { return }
        reading.insert(display)
        let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?
            .processIdentifier
        let rest = magicRest
        Task.detached(priority: .userInitiated) {
            let bars = measure(frame: place.frame, primaryTop: place.primaryTop, magicRest: rest)
            let shown = dock.map { dockReach(pid: $0, frame: place.frame, primaryTop: place.primaryTop) } ?? 0
            let height = max(bars.reach, shown)
            await MainActor.run {
                reading.remove(display)
                if let magic = bars.magicWindow, magic > 0 { magicRest = magicRest == 0 ? magic : min(magicRest, magic) }
                seen[display] = height
                done(height)
            }
        }
    }

    /// Reads every screen's bar at launch, so the first island already knows.
    static func prime() {
        for screen in NSScreen.screens { read(screen) { _ in } }
    }

    private static func place(of screen: NSScreen) -> (frame: CGRect, primaryTop: CGFloat)? {
        NSScreen.screens.first.map { (screen.frame, $0.frame.maxY) }
    }

    private static func number(of screen: NSScreen) -> CGDirectDisplayID {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
    }

    /// How far the system's Dock reaches up from the bottom of `frame` right now. A Dock that hides itself is not in
    /// `visibleFrame`, and its window covers the whole screen whether it shows or not, so its place is read through
    /// Accessibility: its list's frame sits just below the screen's bottom edge while hidden and rises as it shows.
    /// 0 without Accessibility. Safe off the main thread.
    nonisolated private static func dockReach(pid: pid_t, frame: CGRect, primaryTop: CGFloat) -> CGFloat {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &children) == .success,
            let elements = children as? [AXUIElement]
        else { return 0 }
        var reach: CGFloat = 0
        for element in elements {
            var position: CFTypeRef?
            var size: CFTypeRef?
            var origin = CGPoint.zero
            var extent = CGSize.zero
            guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
                AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
                let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
                AXValueGetValue(position as! AXValue, .cgPoint, &origin),
                AXValueGetValue(size as! AXValue, .cgSize, &extent)
            else { continue }
            // Accessibility measures from the primary display's top edge, y down, like window bounds.
            let rect = CGRect(x: origin.x, y: primaryTop - origin.y - extent.height, width: extent.width, height: extent.height)
            // Along this screen's bottom (a Dock on the left or right is not under the island).
            guard rect.minY - frame.minY < 40, rect.maxX > frame.minX, rect.minX < frame.maxX,
                rect.width > rect.height
            else { continue }
            reach = max(reach, rect.maxY - frame.minY)
        }
        return max(reach, 0)
    }

    /// `frame` is the screen's, `primaryTop` the top of the primary display, both in AppKit coordinates. Safe off the
    /// main thread: it reads only the window list.
    /// Magic Dock is read on its own terms (`ReplacementDock`): its window says whether its dock shows, its settings
    /// how tall the dock is. `magicWindow` is that window's height, to learn its size at rest.
    nonisolated private static func measure(
        frame: CGRect, primaryTop: CGFloat, magicRest: CGFloat
    ) -> (reach: CGFloat, magicWindow: CGFloat?) {
        guard
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
        else { return (0, nil) }
        let own = ProcessInfo.processInfo.processIdentifier
        var reach: CGFloat = 0
        var magicWindow: CGFloat?
        for window in windows {
            // The system's Dock is in the visible frame already; the window server's own windows are not bars.
            let owner = window[kCGWindowOwnerName as String] as? String
            guard owner != "Dock", owner != "Window Server", (window[kCGWindowOwnerPID as String] as? pid_t) != own,
                (window[kCGWindowLayer as String] as? Int ?? 0) > 0,
                (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                let flipped = CGRect(dictionaryRepresentation: bounds)
            else { continue }
            // Window bounds measure from the primary display's top edge, y down.
            let rect = CGRect(
                x: flipped.minX, y: primaryTop - flipped.maxY, width: flipped.width, height: flipped.height)
            if owner == ReplacementDock.magicDockOwner {
                guard rect.minY - frame.minY < 40, rect.minY >= frame.minY - 4, rect.width >= frame.width / 3,
                    rect.intersects(frame)
                else { continue }
                magicWindow = max(magicWindow ?? 0, rect.height)
                let settings = magicDockSettings()
                guard settings?.bottom ?? true else { continue }
                let shows =
                    !(settings?.hides ?? true)
                    || ReplacementDock.shows(
                        windowHeight: rect.height, restHeight: magicRest, screenHeight: frame.height)
                if shows { reach = max(reach, ReplacementDock.reach(iconSize: settings?.iconSize)) }
                continue
            }
            // A bar along the bottom: it may float a little above the edge, like the Dock does.
            guard rect.minY - frame.minY < 40, rect.minY >= frame.minY - 4, rect.width >= frame.width / 3,
                rect.height < frame.height * 0.4,
                rect.intersects(frame)
            else { continue }
            reach = max(reach, rect.maxY - frame.minY)
        }
        return (reach, magicWindow)
    }

    /// Magic Dock's dock settings, as it stores them; nil when they cannot be read.
    nonisolated private static func magicDockSettings() -> ReplacementDock.Settings? {
        guard
            let text = CFPreferencesCopyAppValue(
                "dockSettings" as CFString, ReplacementDock.magicDockDomain as CFString) as? String
        else { return nil }
        return ReplacementDock.Settings(dockSettings: text)
    }
}
