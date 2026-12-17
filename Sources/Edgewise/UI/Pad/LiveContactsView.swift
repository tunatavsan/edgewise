import AppKit
import EdgewiseCore
import QuartzCore
import SwiftUI

/// The fingers on the glass, drawn live over the trackpad: soft contact light, a short trail, and the zone under a
/// finger lighting up in its hue. Touches arrive about 125 times a second on the touch queue; this view reads the
/// latest snapshot once per display frame (a display link at the display's rate, 120 Hz on ProMotion) and moves a few
/// layers, so SwiftUI never sees the touch rate.
///
/// It also notices when a touch made a gesture in a zone (a slide, a tap, a flick), so the window can select the zone
/// the user just touched on the real trackpad.
final class LiveContactsView: NSView {
    var live: LiveTouches?
    var padLayout: PadLayout? { didSet { if padLayout != oldValue { needsRender = true } } }
    var categories: [PadZone: ActionCategory] = [:] { didSet { if categories != oldValue { needsRender = true } } }
    /// Called on the main thread with the zone a touch just used, while the window is key.
    var onTouchedZone: ((PadZone) -> Void)?
    /// Zones light up under a finger.
    var lightsZones = true

    private var link: CADisplayLink?
    private var sprites: [Int: ContactSprite] = [:]
    private var zoneLights: [PadZone: ZoneLight] = [:]
    private var tracks: [Int: TouchTrack] = [:]
    private var lastSnapshot = LiveTouches.Snapshot()
    private var primer: [LiveTouches.Snapshot] = []
    private var primed = false
    private var needsRender = true
    private var palette = Palette()

    init(live: LiveTouches?) {
        self.live = live
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // Touch data has y growing upwards, like an unflipped view.
    override var isFlipped: Bool { false }
    // The drawing under this view takes the clicks.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Rounds the glass's corners so light never spills past them.
    var cornerRadius: CGFloat = 0 {
        didSet { layer?.cornerRadius = cornerRadius }
    }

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
        resolvePalette()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        resolvePalette()
        needsRender = true
    }

    override func layout() {
        super.layout()
        if !primed, !primer.isEmpty, bounds.width > 0 {
            primed = true
            resolvePalette()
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
        let animating =
            sprites.values.contains { $0.isAnimating(at: link.targetTimestamp) }
            || zoneLights.values.contains { $0.isAnimating }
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
            track(contact, claimed: contact.id == snapshot.claimedID, time: snapshot.time)
        }
        for (id, sprite) in sprites where !present.contains(id) && sprite.lifted == nil {
            sprite.lifted = now
        }
        for id in tracks.keys where !present.contains(id) {
            finishTrack(id)
        }
    }

    private func makeSprite(id: Int, now: CFTimeInterval) -> ContactSprite {
        let sprite = ContactSprite(born: now)
        layer?.addSublayer(sprite.trail)
        layer?.addSublayer(sprite.halo)
        layer?.addSublayer(sprite.core)
        sprites[id] = sprite
        return sprite
    }

    // MARK: - Touch to select

    /// One touch from landing to lifting, enough to tell a slide, a tap and a flick apart.
    private struct TouchTrack {
        var start: CGPoint
        var startTime: Double
        var last: CGPoint
        var lastTime: Double
        var claimed: Bool
        var maxTravel: Double
    }

    private func track(_ contact: Contact, claimed: Bool, time: Double) {
        let point = CGPoint(x: contact.x, y: contact.y)
        if contact.lifting {
            if tracks[contact.id] != nil { finishTrack(contact.id) }
            return
        }
        guard var track = tracks[contact.id] else {
            tracks[contact.id] = TouchTrack(
                start: point, startTime: time, last: point, lastTime: time, claimed: claimed, maxTravel: 0)
            return
        }
        track.last = point
        track.lastTime = time
        track.claimed = track.claimed || claimed
        track.maxTravel = max(track.maxTravel, millimetres(from: track.start, to: point))
        tracks[contact.id] = track
    }

    private func finishTrack(_ id: Int) {
        guard let track = tracks.removeValue(forKey: id), let padLayout, let onTouchedZone,
            window?.isKeyWindow == true, let zone = padLayout.zone(at: track.start)
        else { return }
        let duration = track.lastTime - track.startTime
        let sideways = abs(track.last.x - track.start.x) * padLayout.surface.widthMillimetres
        var used: PadZone?
        switch zone {
        case .edge, .top:
            // Slides and scrubs are claimed by the engine while they run.
            if track.claimed { used = zone }
        case .bottom, .corner:
            // The strip holds two gestures, told apart by movement alone: a tap stays within 2 mm and selects the
            // third it landed in; a flick moves 9 mm or more sideways and selects the flick.
            if duration < 350, track.maxTravel <= 2 { used = zone }
            if case .bottom = zone, duration < 450, sideways >= 9 { used = .flick }
        case .flick:
            // `zone(at:)` never answers the flick: a touch lands in a third of the strip.
            break
        }
        if let used { onTouchedZone(used) }
    }

    private func millimetres(from a: CGPoint, to b: CGPoint) -> Double {
        let surface = padLayout?.surface ?? Theme.Metrics.fallbackSurface
        return hypot((b.x - a.x) * surface.widthMillimetres, (b.y - a.y) * surface.heightMillimetres)
    }

    // MARK: - Drawing

    private func render(now: CFTimeInterval) {
        needsRender = false
        guard bounds.width > 0, bounds.height > 0 else { return }
        let surface = padLayout?.surface ?? Theme.Metrics.fallbackSurface
        let millimetre = bounds.width / CGFloat(surface.widthMillimetres)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderZoneLights(now: now)
        for (id, sprite) in sprites {
            if sprite.isGone(at: now) {
                sprite.remove()
                sprites[id] = nil
                continue
            }
            let tint = sprite.claimed ? tint(at: sprite.position) : nil
            sprite.render(in: bounds.size, millimetre: millimetre, tint: tint, palette: palette, now: now)
        }
        CATransaction.commit()
    }

    private func renderZoneLights(now: CFTimeInterval) {
        guard let padLayout else { return }
        var touched = Set<PadZone>()
        if lightsZones {
            for (id, sprite) in sprites where sprite.lifted == nil {
                guard var zone = padLayout.zone(at: sprite.position) else { continue }
                // A finger in the strip that starts moving sideways is flicking: the light spreads along the strip.
                if case .bottom = zone, let track = tracks[id],
                    abs(track.last.x - track.start.x) * padLayout.surface.widthMillimetres >= Self.flickLightMillimetres
                {
                    zone = .flick
                }
                if (categories[zone] ?? .none) != .none { touched.insert(zone) }
            }
        }
        for zone in PadZone.all {
            guard let rect = padLayout.reach(of: zone) else { continue }
            let light = zoneLights[zone] ?? makeZoneLight(zone)
            let colour = palette.tints[categories[zone] ?? .none] ?? palette.accent
            light.render(
                frame: CGRect(
                    x: rect.minX * bounds.width, y: rect.minY * bounds.height, width: rect.width * bounds.width,
                    height: rect.height * bounds.height),
                colour: colour, on: touched.contains(zone), now: now)
        }
    }

    /// Sideways travel in the strip after which a finger's light reads as a flick, millimetres: well before the 9 mm a
    /// flick needs, so the light answers while the finger moves.
    private static let flickLightMillimetres = 4.0

    private func makeZoneLight(_ zone: PadZone) -> ZoneLight {
        let light = ZoneLight(zone: zone)
        layer?.insertSublayer(light.layer, at: 0)
        zoneLights[zone] = light
        return light
    }

    private func tint(at point: CGPoint) -> CGColor {
        let zone = padLayout?.zone(at: point)
        let category = zone.flatMap { categories[$0] } ?? .none
        return category == .none ? palette.accent : (palette.tints[category] ?? palette.accent)
    }

    private func resolvePalette() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            palette.dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            palette.accent = NSColor.controlAccentColor.cgColor
            var tints: [ActionCategory: CGColor] = [:]
            for category in ActionCategory.allCases { tints[category] = category.nsTint.cgColor }
            palette.tints = tints
        }
    }

    struct Palette {
        var accent = NSColor.controlAccentColor.cgColor
        var tints: [ActionCategory: CGColor] = [:]
        var dark = true
    }
}

/// A zone's light: its hue rising from the pad's edge, fading in fast under a finger and out slowly after it.
@MainActor private final class ZoneLight {
    let layer = CAGradientLayer()
    let zone: PadZone
    private var level: Double = 0
    private var target: Double = 0
    private var lastTime: CFTimeInterval?

    init(zone: PadZone) {
        self.zone = zone
        layer.opacity = 0
        switch zone {
        case .edge(.left):
            layer.startPoint = CGPoint(x: 0, y: 0.5)
            layer.endPoint = CGPoint(x: 1, y: 0.5)
        case .edge(.right):
            layer.startPoint = CGPoint(x: 1, y: 0.5)
            layer.endPoint = CGPoint(x: 0, y: 0.5)
        case .top, .corner:
            layer.startPoint = CGPoint(x: 0.5, y: 1)
            layer.endPoint = CGPoint(x: 0.5, y: 0)
        default:
            layer.startPoint = CGPoint(x: 0.5, y: 0)
            layer.endPoint = CGPoint(x: 0.5, y: 1)
        }
    }

    var isAnimating: Bool { abs(level - target) > 0.001 }

    func render(frame: CGRect, colour: CGColor, on: Bool, now: CFTimeInterval) {
        target = on ? 1 : 0
        let step = lastTime.map { now - $0 } ?? 0
        lastTime = now
        // Rise within a few frames, fall over `zoneFade`: linear in time, as light is, at the display's rate.
        let rate = target > level ? 1 / Motion.zoneRise : 1 / Motion.zoneFade
        level = target > level ? min(target, level + step * rate) : max(target, level - step * rate)
        layer.frame = frame
        layer.colors = [colour.copy(alpha: 0.42) ?? colour, colour.copy(alpha: 0.1) ?? colour]
        layer.opacity = Float(level)
    }
}

/// One finger: a soft bloom of light where it touches, a bright core and a short trail. Positions are kept
/// normalised so a resize redraws them in place.
@MainActor private final class ContactSprite {
    let trail = CAShapeLayer()
    let halo = CAGradientLayer()
    let core = CAGradientLayer()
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
        halo.type = .radial
        halo.startPoint = CGPoint(x: 0.5, y: 0.5)
        halo.endPoint = CGPoint(x: 1, y: 1)
        core.type = .radial
        core.startPoint = CGPoint(x: 0.5, y: 0.5)
        core.endPoint = CGPoint(x: 1, y: 1)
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
        in bounds: CGSize, millimetre: CGFloat, tint: CGColor?, palette: LiveContactsView.Palette, now: CFTimeInterval
    ) {
        history.removeAll { now - $0.time > Motion.fingerTrail }
        let appear = easeOut(min(1, (now - born) / Motion.fingerAppear))
        let fade = lifted.map { min(1, (now - $0) / Motion.fingerFade) } ?? 0
        let visibility = Float(appear * (1 - fade))
        // A fingertip reads 0.5-1 in contact size and covers 8-10 mm; a palm is larger and drawn dimmer.
        let palm = size > 1.2
        let diameter = (5 + 4 * min(size, 2.2)) * millimetre
        let scale = (0.6 + 0.4 * appear) * (1 + 0.25 * fade)
        let centre = CGPoint(x: position.x * bounds.width, y: position.y * bounds.height)

        // Light on dark glass; on silver a finger reads as a soft shadow with a lit rim.
        let base: CGColor = tint ?? (palette.dark ? CGColor(gray: 1, alpha: 1) : CGColor(gray: 0.12, alpha: 1))
        let strength: CGFloat = palm ? 0.35 : 1

        let disc = diameter * scale
        core.bounds = CGRect(x: 0, y: 0, width: disc, height: disc)
        core.position = centre
        // A lens rather than a blot: the rim is the brightest part and the centre lets the glass (and a zone's word,
        // drawn above with its halo) show through.
        core.colors = [
            base.copy(alpha: (tint == nil ? 0.6 : 0.7) * strength) ?? base,
            base.copy(alpha: (tint == nil ? 0.8 : 0.9) * strength) ?? base,
            base.copy(alpha: 0) ?? base,
        ]
        core.locations = [0, 0.6, 1]
        core.opacity = visibility

        let glow = disc * (tint == nil ? 2.6 : 3.4)
        halo.bounds = CGRect(x: 0, y: 0, width: glow, height: glow)
        halo.position = centre
        halo.colors = [
            base.copy(alpha: (tint == nil ? (palette.dark ? 0.22 : 0.1) : 0.42) * strength) ?? base,
            base.copy(alpha: 0) ?? base,
        ]
        halo.opacity = visibility

        let path = CGMutablePath()
        let points = history.map { CGPoint(x: $0.point.x * bounds.width, y: $0.point.y * bounds.height) }
        if let first = points.first, points.count > 1 {
            path.move(to: first)
            for point in points.dropFirst() { path.addLine(to: point) }
            path.addLine(to: centre)
        }
        trail.path = path
        trail.lineWidth = diameter * 0.42
        trail.strokeColor = base.copy(alpha: (tint == nil ? 0.16 : 0.34) * strength)
        trail.opacity = visibility
    }

    private func easeOut(_ t: Double) -> Double { 1 - pow(1 - t, 3) }
}

/// SwiftUI wrapper for the live contacts.
struct LiveContacts: NSViewRepresentable {
    let live: LiveTouches
    let layout: PadLayout
    let categories: [PadZone: ActionCategory]
    let cornerRadius: CGFloat
    var lightsZones = true
    var onTouchedZone: ((PadZone) -> Void)?
    @Environment(\.fingerPrimer) private var primer

    func makeNSView(context: Context) -> LiveContactsView {
        LiveContactsView(live: live)
    }

    func updateNSView(_ view: LiveContactsView, context: Context) {
        view.live = live
        view.padLayout = layout
        view.categories = categories
        view.cornerRadius = cornerRadius
        view.lightsZones = lightsZones
        view.onTouchedZone = onTouchedZone
        view.setPrimer(primer)
    }
}

extension EnvironmentValues {
    /// Touch frames a snapshot plays through the live drawing before it is captured.
    @Entry var fingerPrimer: [LiveTouches.Snapshot] = []
}
