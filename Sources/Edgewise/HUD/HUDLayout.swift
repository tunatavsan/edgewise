import AppKit
import EdgewiseCore

/// Every size and place of the HUD, in points, from the approved mockup (`hud2.html`, drawn on a 1512 × 982 screen).
enum HUDMetrics {
    // MARK: Level capsule (right edge volume, left edge brightness)

    static let capsule = CGSize(width: 58, height: 250)
    /// From the screen's side (beside a side Dock, from the Dock).
    static let edgeInset: CGFloat = 12
    /// The level's glyph: a 24 pt box whose top is 15 pt below the capsule's.
    static let glyphTop: CGFloat = 15
    static let glyph: CGFloat = 24
    /// The track inside the capsule.
    static let trackSide: CGFloat = 13
    static let trackTop: CGFloat = 52
    static let trackBottom: CGFloat = 13
    static let trackRadius: CGFloat = 16
    static var trackHeight: CGFloat { capsule.height - trackTop - trackBottom }
    /// How far a capsule stands off screen before it slides in; its tag travels this much further.
    static let edgeTravel: CGFloat = 90
    static let tagTravelShare: CGFloat = 1.4
    /// The tag: beside the capsule, its centre on the fill's tip.
    static let tagGap: CGFloat = 14
    static let tagHeight: CGFloat = 40
    static let tagPadding: CGFloat = 16
    static let tagSpacing: CGFloat = 9
    /// A full pull past a wall: the capsule reaches this much further and thins by this much.
    static let stretchReach: CGFloat = 26
    static let stretchThinning: CGFloat = 5
    /// With the XDR boost on, the system's cap sits at this share of the track and the boost fills the rest.
    static let capShare = 0.72

    // MARK: Song card

    static let card = CGSize(width: 470, height: 112)
    static let cardRadius: CGFloat = 30
    /// From the Dock's top edge (or any bar along the bottom) to the card's bottom.
    static let aboveDock: CGFloat = 15
    static let cardLeading: CGFloat = 16
    static let cardTrailing: CGFloat = 22
    static let cardSpacing: CGFloat = 16
    static let cover: CGFloat = 80
    static let coverRadius: CGFloat = 17
    static let badge: CGFloat = 24
    /// The card rises this far as it grows from `riseScale` of its size.
    static let riseTravel: CGFloat = 150
    static let riseScale = 0.9
    /// A next or previous song slides this far, a song that changed by itself rises this far.
    static let songTravel: CGFloat = 28
    static let songRise: CGFloat = 10
    static let progressHeight: CGFloat = 5
    static let ghost = CGSize(width: 3, height: 11)
    static let playState: CGFloat = 34
    /// The skip chip, beside the card on the side of the tap.
    static let chipHeight: CGFloat = 46
    static let chipGap: CGFloat = 16

    // MARK: Top strip (window placement, switcher)

    static let strip = CGSize(width: 316, height: 84)
    static let stripRadius: CGFloat = 28
    static let stripPadding: CGFloat = 18
    /// Below the menu bar or the notch.
    static let belowBar: CGFloat = 7
    static let slot = CGSize(width: 82, height: 60)
    static let slotRadius: CGFloat = 16
    static let mini = CGSize(width: 46, height: 30)
    static let miniRadius: CGFloat = 6
    static let label: CGFloat = 32
    static let labelGap: CGFloat = 10
    static let labelPadding: CGFloat = 14
    /// The strip drops from this far up, growing from these shares of its width and height.
    static let dropTravel: CGFloat = 70
    static let dropWidth = 0.55
    static let dropHeight = 0.3
    static let previewRadius: CGFloat = 18
    /// The highlight and the preview lean this share of a step toward where the finger heads.
    static let highlightLean = 0.35
    static let previewLean = 0.2
    /// The switcher: one tile per item, at most this many in view.
    static let tile = CGSize(width: 60, height: 60)
    static let tileIcon: CGFloat = 40
    static let tileSpacing: CGFloat = 4
    static let tilesInView = 9

    // MARK: Toast

    static let toastHeight: CGFloat = 46
    static let toastDetailHeight: CGFloat = 58
    static let toastCornerInset: CGFloat = 18
    static let toastBelowBar: CGFloat = 13
    static let toastMaxWidth: CGFloat = 420
    static let toastGap: CGFloat = 12
}

/// One screen as the HUD lays itself out on it, in the panel's own coordinates (top left origin, y down).
struct HUDScreen: Equatable {
    /// The screen's frame in AppKit's global coordinates (origin at the bottom left of the primary display).
    var frame: CGRect
    /// The part free of the menu bar and the Dock, same coordinates.
    var visible: CGRect
    /// Where the menu bar or the notch ends, from the top.
    var top: CGFloat
    /// Where the Dock or another bar along the bottom begins, from the top.
    var bottom: CGFloat

    var size: CGSize { frame.size }

    /// Left and right of the free area, from the screen's left: a Dock on a side moves the capsules in.
    var leftEdge: CGFloat { visible.minX - frame.minX }
    var rightEdge: CGFloat { visible.maxX - frame.minX }

    /// A rectangle in global AppKit coordinates, in the panel's.
    func local(_ global: CGRect) -> CGRect {
        CGRect(x: global.minX - frame.minX, y: frame.maxY - global.maxY, width: global.width, height: global.height)
    }

    /// The layout of a screen 1512 × 982 points like the mockup's, with a 37 pt menu bar and a 77 pt Dock; used by
    /// snapshots and as a fallback.
    static let sample = HUDScreen(
        frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visible: CGRect(x: 0, y: 77, width: 1512, height: 868),
        top: 37, bottom: 905)

    /// `screen` as it is now. `bottomBar` is how far a replacement dock reaches up from the bottom, when one is seen.
    @MainActor static func of(_ screen: NSScreen, bottomBar: CGFloat = 0) -> HUDScreen {
        let frame = screen.frame
        let visible = screen.visibleFrame
        // With the menu bar hidden (a full-screen app) the strip still hangs below the notch.
        let top = max(frame.maxY - visible.maxY, screen.safeAreaInsets.top)
        let dock = max(visible.minY - frame.minY, bottomBar)
        return HUDScreen(frame: frame, visible: visible, top: top, bottom: frame.height - dock)
    }
}

/// Where each part of the HUD stands on a screen when it is at rest, in panel coordinates.
extension HUDScreen {
    /// The level capsule's rectangle on `side`.
    func capsule(on side: HUDSide) -> CGRect {
        let size = HUDMetrics.capsule
        let x = side == .right ? rightEdge - HUDMetrics.edgeInset - size.width : leftEdge + HUDMetrics.edgeInset
        return CGRect(x: x, y: (frame.height / 2 - size.height / 2).rounded(), width: size.width, height: size.height)
    }

    var card: CGRect {
        let size = HUDMetrics.card
        return CGRect(
            x: (frame.width / 2 - size.width / 2).rounded(), y: bottom - HUDMetrics.aboveDock - size.height,
            width: size.width, height: size.height)
    }

    /// The top strip, `width` wide.
    func strip(width: CGFloat) -> CGRect {
        CGRect(
            x: (frame.width / 2 - width / 2).rounded(), y: top + HUDMetrics.belowBar, width: width,
            height: HUDMetrics.strip.height)
    }
}

enum HUDSide: Sendable, Equatable {
    case left, right

    /// Away from the middle of the screen: +1 right, -1 left.
    var outward: CGFloat { self == .right ? 1 : -1 }
}

// MARK: - Replacement docks

/// The Dock counts in `visibleFrame`; an app that replaces it (a window of another app above the normal level, along
/// the bottom edge or floating just above it, at least a third of the screen wide and under 40 % of its height) does
/// not. The card must still
/// rise above it, so the HUD looks for one when it comes up. Window bounds need no permission.
@MainActor enum BottomBar {
    private static var seen: [CGDirectDisplayID: (height: CGFloat, at: Double)] = [:]

    /// How far a bar of another app reaches up from `screen`'s bottom edge; 0 when there is none.
    ///
    /// Reading the window list takes several milliseconds, more than a 120 Hz frame, so it is read on the main thread
    /// only the first time for a screen. After that the last height answers at once and, when it is over two seconds
    /// old, a fresh one is read off the main thread; `changed` runs if it differs. `prime()` reads every screen at
    /// launch, so even the first card does not wait.
    static func height(on screen: NSScreen, now: Double, changed: @escaping @MainActor () -> Void) -> CGFloat {
        let display = number(of: screen)
        guard let kept = seen[display] else {
            let height = place(of: screen).map { measure(frame: $0.frame, primaryTop: $0.primaryTop) } ?? 0
            seen[display] = (height, now)
            return height
        }
        if now - kept.at >= 2, let place = place(of: screen) {
            seen[display] = (kept.height, now)
            refresh(display, place, changed: changed)
        }
        return kept.height
    }

    /// Reads every screen's bar off the main thread.
    static func prime() {
        for screen in NSScreen.screens {
            guard let place = place(of: screen) else { continue }
            refresh(number(of: screen), place, changed: {})
        }
    }

    private static func place(of screen: NSScreen) -> (frame: CGRect, primaryTop: CGFloat)? {
        NSScreen.screens.first.map { (screen.frame, $0.frame.maxY) }
    }

    private static func refresh(
        _ display: CGDirectDisplayID, _ place: (frame: CGRect, primaryTop: CGFloat),
        changed: @escaping @MainActor () -> Void
    ) {
        Task.detached(priority: .userInitiated) {
            let height = measure(frame: place.frame, primaryTop: place.primaryTop)
            await MainActor.run {
                let before = seen[display]?.height
                seen[display] = (height, CACurrentMediaTime())
                if before != height { changed() }
            }
        }
    }

    /// The last height seen on `screen`, without looking again.
    static func known(on screen: NSScreen) -> CGFloat { seen[number(of: screen)]?.height ?? 0 }

    private static func number(of screen: NSScreen) -> CGDirectDisplayID {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
    }

    /// `frame` is the screen's, `primaryTop` the top of the primary display, both in AppKit coordinates. Safe off the
    /// main thread: it reads only the window list.
    nonisolated private static func measure(frame: CGRect, primaryTop: CGFloat) -> CGFloat {
        guard
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
        else { return 0 }
        let own = ProcessInfo.processInfo.processIdentifier
        var reach: CGFloat = 0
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
            // A bar along the bottom: it may float a little above the edge, like the Dock does.
            guard rect.minY - frame.minY < 40, rect.minY >= frame.minY - 4, rect.width >= frame.width / 3,
                rect.height < frame.height * 0.4,
                rect.intersects(frame)
            else { continue }
            reach = max(reach, rect.maxY - frame.minY)
        }
        return reach
    }
}
