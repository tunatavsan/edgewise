import AppKit
import EdgewiseCore
import QuartzCore
import SwiftUI

/// The fingers on the trackpad, drawn live over the zone drawing. Touches arrive about 125 times a second on the
/// touch queue; this view reads the latest snapshot once per display frame (a display link at the display's rate,
/// 120 Hz on ProMotion) and moves a few layers, so SwiftUI never sees the touch rate.
final class LiveFingersView: NSView {
    var live: LiveTouches?
    var padLayout: PadLayout? { didSet { if padLayout != oldValue { needsRender = true } } }
    var categories: [PadZone: ActionCategory] = [:] { didSet { if categories != oldValue { needsRender = true } } }

    private var link: CADisplayLink?
    private var sprites: [Int: FingerSprite] = [:]
    private var lastSnapshot = LiveTouches.Snapshot()
    private var primer: [LiveTouches.Snapshot] = []
    private var primed = false
    private var needsRender = true
    private var colours = Colours()

    init(live: LiveTouches?) {
        self.live = live
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // Touch data has y growing upwards, like an unflipped view.
    override var isFlipped: Bool { false }
    // The zone drawing under this view takes the clicks.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// A sequence of snapshots played through at once, so an offscreen snapshot shows fingers with their trails.
    func setPrimer(_ snapshots: [LiveTouches.Snapshot]) {
        guard snapshots != primer else { return }
        primer = snapshots
        primed = false
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        // Follows the display the view is on, and stops by itself while the view is hidden or off screen.
        let link = displayLink(target: self, selector: #selector(frame(_:)))
        // Set once, before it runs: changing the range on a running link can leave the display stuck at one rate.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        resolveColours()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        resolveColours()
        needsRender = true
    }

    override func layout() {
        super.layout()
        if !primed, !primer.isEmpty, bounds.width > 0 {
            primed = true
            resolveColours()
            let start = CACurrentMediaTime()
            for (index, snapshot) in primer.enumerated() {
                ingest(snapshot, now: start + Double(index) / 120)
            }
            // Let the newest touch finish appearing, as it would a few frames later on screen.
            render(now: start + Double(primer.count) / 120 + Motion.fingerAppear)
            return
        }
        render(now: CACurrentMediaTime())
    }

    @objc private func frame(_ link: CADisplayLink) {
        guard let live else { return }
        let snapshot = live.read()
        let animating = sprites.values.contains { $0.isAnimating(at: link.targetTimestamp) }
        guard snapshot != lastSnapshot || animating || needsRender else { return }
        if snapshot != lastSnapshot { ingest(snapshot, now: link.targetTimestamp) }
        render(now: link.targetTimestamp)
    }

    // MARK: - Model

    private func ingest(_ snapshot: LiveTouches.Snapshot, now: CFTimeInterval) {
        lastSnapshot = snapshot
        var present = Set<Int>()
        for contact in snapshot.contacts {
            present.insert(contact.id)
            // A new touch that reuses the id of one still fading out starts fresh.
            if let old = sprites[contact.id], old.lifted != nil, !contact.lifting {
                old.remove()
                sprites[contact.id] = nil
            }
            let sprite = sprites[contact.id] ?? makeSprite(id: contact.id, now: now)
            sprite.update(with: contact, claimed: contact.id == snapshot.claimedID, now: now)
        }
        for (id, sprite) in sprites where !present.contains(id) && sprite.lifted == nil {
            sprite.lifted = now
        }
    }

    private func makeSprite(id: Int, now: CFTimeInterval) -> FingerSprite {
        let sprite = FingerSprite(born: now)
        layer?.addSublayer(sprite.trail)
        layer?.addSublayer(sprite.halo)
        layer?.addSublayer(sprite.core)
        sprites[id] = sprite
        return sprite
    }

    // MARK: - Drawing

    private func render(now: CFTimeInterval) {
        needsRender = false
        guard bounds.width > 0, bounds.height > 0 else { return }
        let millimetre = bounds.width / CGFloat(padLayout?.surface.widthMillimetres ?? Surface.macBookPro14.widthMillimetres)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (id, sprite) in sprites {
            if sprite.isGone(at: now) {
                sprite.remove()
                sprites[id] = nil
                continue
            }
            let tint = sprite.claimed ? colour(forClaimedAt: sprite.position) : nil
            sprite.render(in: bounds.size, millimetre: millimetre, tint: tint, colours: colours, now: now)
        }
        CATransaction.commit()
    }

    private func colour(forClaimedAt point: CGPoint) -> CGColor {
        let zone = padLayout?.zone(at: point)
        let category = zone.flatMap { categories[$0] } ?? .none
        return category == .none ? colours.accent : (colours.tints[category] ?? colours.accent)
    }

    private func resolveColours() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            colours.finger = Tints.finger.cgColor
            colours.accent = NSColor.controlAccentColor.cgColor
            colours.dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            var tints: [ActionCategory: CGColor] = [:]
            for category in ActionCategory.allCases { tints[category] = category.nsTint.cgColor }
            colours.tints = tints
        }
    }

    struct Colours {
        var finger = NSColor.white.cgColor
        var accent = NSColor.controlAccentColor.cgColor
        var tints: [ActionCategory: CGColor] = [:]
        var dark = true
    }
}

/// One finger: a soft halo, a disc and a short trail. Positions are kept normalised so a resize redraws them in place.
@MainActor private final class FingerSprite {
    let trail = CAShapeLayer()
    let halo = CALayer()
    let core = CALayer()
    let born: CFTimeInterval
    var lifted: CFTimeInterval?
    var claimed = false
    private(set) var position = CGPoint.zero
    private var size = 0.8
    private var history: [(point: CGPoint, time: CFTimeInterval)] = []

    init(born: CFTimeInterval) {
        self.born = born
        trail.fillColor = nil
        trail.lineCap = .round
        trail.lineJoin = .round
        core.borderWidth = 1
        core.shadowOffset = CGSize(width: 0, height: -1)
        for layer in [trail, halo, core] as [CALayer] { layer.opacity = 0 }
    }

    func update(with contact: Contact, claimed: Bool, now: CFTimeInterval) {
        position = CGPoint(x: contact.x, y: contact.y)
        size = contact.size
        self.claimed = claimed
        if contact.lifting, lifted == nil { lifted = now }
        if !contact.lifting { history.append((position, now)) }
    }

    func isAnimating(at now: CFTimeInterval) -> Bool {
        lifted != nil || now - born < Motion.fingerAppear || history.count > 1
    }

    func isGone(at now: CFTimeInterval) -> Bool {
        guard let lifted else { return false }
        return now - lifted >= Motion.fingerFade
    }

    func remove() {
        trail.removeFromSuperlayer()
        halo.removeFromSuperlayer()
        core.removeFromSuperlayer()
    }

    func render(
        in bounds: CGSize, millimetre: CGFloat, tint: CGColor?, colours: LiveFingersView.Colours, now: CFTimeInterval
    ) {
        history.removeAll { now - $0.time > Motion.fingerTrail }
        let appear = easeOut(min(1, (now - born) / Motion.fingerAppear))
        let fade = lifted.map { min(1, (now - $0) / Motion.fingerFade) } ?? 0
        let visibility = Float(appear * (1 - fade))
        // A fingertip reads 0.5-1 in contact size and covers 8-10 mm; a palm is larger and drawn dimmer.
        let palm = size > 1.2
        let diameter = (6 + 4.5 * min(size, 2.2)) * millimetre
        let scale = (0.55 + 0.45 * appear) * (1 + 0.35 * fade)
        let centre = CGPoint(x: position.x * bounds.width, y: position.y * bounds.height)

        let fill = tint ?? colours.finger
        let disc = diameter * scale
        core.bounds = CGRect(x: 0, y: 0, width: disc, height: disc)
        core.cornerRadius = disc / 2
        core.position = centre
        core.backgroundColor = fill.copy(alpha: palm ? 0.35 : (tint == nil ? 0.82 : 0.95))
        core.borderColor = (tint == nil ? CGColor(gray: colours.dark ? 1 : 0, alpha: 0.25) : CGColor(gray: 1, alpha: 0.7))
        core.shadowColor = tint ?? CGColor(gray: 0, alpha: 1)
        core.shadowRadius = tint == nil ? 4 : 12
        core.shadowOpacity = tint == nil ? (colours.dark ? 0.5 : 0.22) : 0.95
        core.shadowPath = CGPath(ellipseIn: core.bounds, transform: nil)
        core.opacity = visibility

        let glow = disc * (tint == nil ? 1.5 : 2.3)
        halo.bounds = CGRect(x: 0, y: 0, width: glow, height: glow)
        halo.cornerRadius = glow / 2
        halo.position = centre
        halo.backgroundColor = fill.copy(alpha: tint == nil ? 0.1 : 0.2)
        halo.opacity = visibility

        let path = CGMutablePath()
        let points = history.map { CGPoint(x: $0.point.x * bounds.width, y: $0.point.y * bounds.height) }
        if let first = points.first, points.count > 1 {
            path.move(to: first)
            for point in points.dropFirst() { path.addLine(to: point) }
            path.addLine(to: centre)
        }
        trail.path = path
        trail.lineWidth = diameter * 0.55
        trail.strokeColor = fill.copy(alpha: tint == nil ? 0.18 : 0.32)
        trail.opacity = visibility
    }

    private func easeOut(_ t: Double) -> Double { 1 - pow(1 - t, 3) }
}

/// SwiftUI wrapper for the live fingers.
struct LiveFingers: NSViewRepresentable {
    let live: LiveTouches
    let layout: PadLayout
    let categories: [PadZone: ActionCategory]
    @Environment(\.fingerPrimer) private var primer

    func makeNSView(context: Context) -> LiveFingersView {
        LiveFingersView(live: live)
    }

    func updateNSView(_ view: LiveFingersView, context: Context) {
        view.live = live
        view.padLayout = layout
        view.categories = categories
        view.setPrimer(primer)
    }
}

extension EnvironmentValues {
    /// Touch frames a snapshot plays through the live drawing before it is captured.
    @Entry var fingerPrimer: [LiveTouches.Snapshot] = []
}
