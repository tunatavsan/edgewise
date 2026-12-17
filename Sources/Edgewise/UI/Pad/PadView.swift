import EdgewiseCore
import SwiftUI

/// The trackpad as the window shows it: the slab, the zones' light, the live fingers on its glass, the zones' marks
/// above the fingers, and, where asked, hover, selection, draggable boundaries and a calibration target. The caller
/// decides the width; the height follows the real proportions of the trackpad in use.
///
/// Every change of emphasis moves on its curve (`Motion.hover`, `.select`), each zone on its own, so a zone left
/// mid-way fades from where it was; calibration's target glides from zone to zone (`Motion.target`). The fingers are the exception: they run on the display link
/// (`LiveContacts`) and SwiftUI never animates them.
struct PadView: View {
    let live: LiveTouches
    let settings: EdgewiseSettings
    let surface: Surface
    let width: CGFloat
    var selection: PadZone?
    var target: PadZone?
    /// Hover and click select zones.
    var selectable = false
    var showsHandles = false
    var showsMarks = true
    var onSelect: ((PadZone?) -> Void)?
    /// A touch on the real trackpad used a zone (window key only).
    var onTouchedZone: ((PadZone) -> Void)?
    /// A boundary moved to a normalised point; `ended` once the drag is over.
    var onDragHandle: ((PadHandle, CGPoint, _ ended: Bool) -> Void)?
    /// The pointer moved onto another zone (nil: off every zone).
    var onHover: ((PadZone?) -> Void)?

    @State private var hovered: PadZone?
    @State private var dragging: PadHandle?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionFrame) private var motionFrame

    var height: CGFloat { width * CGFloat(surface.heightMillimetres / surface.widthMillimetres) }

    var body: some View {
        let layout = PadLayout(settings: settings, surface: surface)
        let geometry = PadGeometry(size: CGSize(width: width, height: height), surface: surface)
        let glass = geometry.glass
        let looks = Dictionary(uniqueKeysWithValues: PadZone.all.map { ($0, ZoneLook.make($0, settings: settings)) })
        let dimmed = !settings.enabled && target == nil
        ZStack(alignment: .topLeading) {
            PadSlab(settings: settings, surface: surface)
            ForEach(PadZone.all) { zone in
                ZoneGlow(zone: zone, layout: layout, tint: tint(of: zone, looks), level: level(of: zone, dimmed: dimmed))
            }
            if let pulse = pulse(layout: layout, geometry: geometry, looks: looks) {
                TargetPulse(frame: pulse.frame, tint: pulse.tint, glass: glass, glassRadius: geometry.glassRadius)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            LiveContacts(
                live: live, layout: layout, categories: ZoneLook.categories(settings),
                cornerRadius: geometry.glassRadius, lightsZones: settings.enabled || target != nil,
                onTouchedZone: onTouchedZone
            )
            .frame(width: glass.width, height: glass.height)
            .offset(x: glass.minX, y: glass.minY)
            .allowsHitTesting(false)
            if showsMarks {
                ForEach(PadZone.all) { zone in
                    if let look = looks[zone] {
                        ZoneMark(zone: zone, layout: layout, look: look, level: level(of: zone, dimmed: dimmed))
                    }
                }
                .opacity(dimmed ? 0.45 : 1)
            }
            if selectable {
                hitLayer(layout: layout, geometry: geometry)
            }
            ForEach(grips) { grip in
                // Each grip grows from its own place on the boundary, not from the pad's centre.
                let anchor = gripAnchor(grip.handle, layout: layout, geometry: geometry)
                handleView(
                    grip.handle, layout: layout, geometry: geometry,
                    tint: selection.map { tint(of: $0, looks) } ?? ActionCategory.none.tint
                )
                .modifier(PopEffect(landed: grip.presence, moves: !reduceMotion, anchor: anchor))
                .transition(.pop(reduceMotion: reduceMotion, anchor: anchor))
            }
        }
        .frame(width: width, height: height)
        .animation(Motion.hover.animation(reduceMotion: reduceMotion), value: hovered)
        .animation(Motion.select.animation(reduceMotion: reduceMotion), value: selection)
        .animation(Motion.select.animation(reduceMotion: reduceMotion), value: dimmed)
        .animation(Motion.target.animation(reduceMotion: reduceMotion), value: target)
    }

    private func tint(of zone: PadZone, _ looks: [PadZone: ZoneLook]) -> Color {
        guard let look = looks[zone], look.active else { return ActionCategory.none.tint }
        return look.category.tint
    }

    // MARK: Emphasis

    /// How strongly a zone shows: hovered, selected. In a filmstrip frame, the part the filmed motion moves stands
    /// where it is at that moment.
    private func level(of zone: PadZone, dimmed: Bool) -> ZoneLevel {
        guard !dimmed else { return ZoneLevel() }
        var level = ZoneLevel(hover: selectable && hovered == zone ? 1 : 0, select: selection == zone ? 1 : 0)
        guard let motionFrame else { return level }
        switch motionFrame.scene {
        case .inspectorOpens:
            if zone == selection { level.select = motionFrame.progress(Motion.select) }
        case .zoneChanges(let from):
            let arrived = motionFrame.progress(Motion.select)
            if zone == selection { level.select = arrived } else if zone == from { level.select = 1 - arrived }
        case .calibrationAdvances, .modeChanges:
            break
        }
        return level
    }

    /// A grip's place in the pad's unit square.
    private func gripAnchor(_ handle: PadHandle, layout: PadLayout, geometry: PadGeometry) -> UnitPoint {
        let point = geometry.point(layout.handles[handle] ?? .zero)
        return UnitPoint(x: point.x / max(width, 1), y: point.y / max(height, 1))
    }

    /// Calibration's target: where its light is and in what hue. In a filmstrip frame of the target moving on, part
    /// way from the last target to this one.
    private func pulse(layout: PadLayout, geometry: PadGeometry, looks: [PadZone: ZoneLook]) -> (frame: CGRect, tint: Color)? {
        guard let target, let rect = layout.reach(of: target) else { return nil }
        let frame = geometry.rect(rect)
        let tint = tint(of: target, looks)
        guard let motionFrame, case .calibrationAdvances(let from) = motionFrame.scene,
            let old = from.target.map(CalibrationWords.zone), old != target, let oldRect = layout.reach(of: old)
        else { return (frame, tint) }
        let arrived = motionFrame.progress(Motion.target)
        let start = geometry.rect(oldRect)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * arrived }
        return (
            CGRect(
                x: mix(start.minX, frame.minX), y: mix(start.minY, frame.minY), width: mix(start.width, frame.width),
                height: mix(start.height, frame.height)),
            self.tint(of: old, looks).mix(with: tint, by: min(1, max(0, arrived)))
        )
    }

    private struct Grip: Identifiable {
        let handle: PadHandle
        /// How far it has arrived: 1, but in a filmstrip frame.
        var presence: Double = 1
        var id: PadHandle { handle }
    }

    /// The selected zone's grips.
    private var grips: [Grip] {
        guard showsHandles else { return [] }
        let now = selection?.handles ?? []
        guard let motionFrame else { return now.map { Grip(handle: $0) } }
        let arrived = motionFrame.progress(Motion.select)
        switch motionFrame.scene {
        case .inspectorOpens:
            return now.map { Grip(handle: $0, presence: arrived) }
        case .zoneChanges(let from):
            let before = from.handles
            return now.map { Grip(handle: $0, presence: before.contains($0) ? 1 : arrived) }
                + before.filter { !now.contains($0) }.map { Grip(handle: $0, presence: 1 - arrived) }
        default:
            return now.map { Grip(handle: $0) }
        }
    }

    // MARK: Hover and click

    private func hitLayer(layout: PadLayout, geometry: PadGeometry) -> some View {
        let glass = geometry.glass
        return Color.clear
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let location):
                    let zone = zone(at: location, layout: layout, glass: glass)
                    if zone != hovered {
                        hovered = zone
                        onHover?(zone)
                    }
                case .ended:
                    hovered = nil
                    onHover?(nil)
                }
            }
            .gesture(
                SpatialTapGesture().onEnded { value in
                    onSelect?(zone(at: value.location, layout: layout, glass: glass))
                })
            .accessibilityHidden(true)
    }

    private func zone(at location: CGPoint, layout: PadLayout, glass: CGRect) -> PadZone? {
        guard glass.contains(location) else { return nil }
        let local = CGPoint(x: location.x - glass.minX, y: location.y - glass.minY)
        return layout.pointerZone(at: PadLayout.normalised(local, in: glass.size))
    }

    // MARK: Handles

    private func handleView(_ handle: PadHandle, layout: PadLayout, geometry: PadGeometry, tint: Color) -> some View {
        let glass = geometry.glass
        let anchor = layout.handles[handle] ?? .zero
        let position = geometry.point(anchor)
        let active = dragging == handle
        let millimetres = PadLayout.millimetres(of: handle, in: settings, surface: surface)
        return HandleGrip(handle: handle, tint: tint, active: active)
            .overlay(alignment: .top) {
                if active {
                    Text(Format.millimetres(millimetres))
                        .font(Theme.Typeface.readoutSmall)
                        .contentTransition(.digits(reduceMotion: reduceMotion))
                        .padding(.horizontal, Theme.Space.one)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(.background))
                        .overlay(Capsule().strokeBorder(Ground.hairline, lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
                        .fixedSize()
                        .offset(y: -30)
                        .transition(.swap(distance: 4, reduceMotion: reduceMotion))
                }
            }
            .animation(Motion.hover.animation(reduceMotion: reduceMotion), value: active)
            .position(position)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        if dragging != handle { dragging = handle }
                        let local = CGPoint(x: value.location.x - glass.minX, y: value.location.y - glass.minY)
                        onDragHandle?(handle, PadLayout.normalised(local, in: glass.size), false)
                    }
                    .onEnded { value in
                        let local = CGPoint(x: value.location.x - glass.minX, y: value.location.y - glass.minY)
                        onDragHandle?(handle, PadLayout.normalised(local, in: glass.size), true)
                        dragging = nil
                    }
            )
            .accessibilityElement()
            .accessibilityLabel(PadLayout.label(of: handle))
            .accessibilityValue(Format.millimetres(millimetres))
    }
}

/// A grip on a zone's boundary: a short bar across the line it moves, or a dot for a corner.
private struct HandleGrip: View {
    let handle: PadHandle
    let tint: Color
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let corner = handle == .cornerLeft || handle == .cornerRight
        let long: CGFloat = active ? 30 : 24, short: CGFloat = 6
        Group {
            if corner {
                Circle().frame(width: 11, height: 11)
            } else if handle.isVertical {
                Capsule().frame(width: long, height: short)
            } else {
                Capsule().frame(width: short, height: long)
            }
        }
        .foregroundStyle(.white)
        .overlay {
            if corner {
                Circle().strokeBorder(tint, lineWidth: 2)
            } else {
                Capsule().strokeBorder(tint.opacity(0.9), lineWidth: 1)
            }
        }
        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
        // A generous target around a small grip.
        .padding(10)
        .contentShape(Rectangle())
        .animation(Motion.hover.animation(reduceMotion: reduceMotion), value: active)
    }
}

/// Calibration's target: the zone it asks for, lit in its hue with its grooves bright, and a bloom breathing over them.
/// It is one light, not one per zone: when the target moves on it glides to the next zone (`Motion.target`) rather
/// than fading out here and in there, so the eye follows it.
private struct TargetPulse: View {
    let frame: CGRect
    let tint: Color
    let glass: CGRect
    let glassRadius: CGFloat
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let bloom = TargetLight(rect: frame, glass: glass, glassRadius: glassRadius, tint: tint, part: .bloom)
        ZStack {
            TargetLight(rect: frame, glass: glass, glassRadius: glassRadius, tint: tint, part: .steady)
            if isSnapshot || reduceMotion {
                bloom
            } else {
                // Breathing is a loop, not a change: an even ease in and out, the one place a plain curve belongs.
                bloom.phaseAnimator([false, true]) { content, bright in
                    content.opacity(bright ? 1 : 0.3)
                } animation: { _ in
                    .easeInOut(duration: Motion.breath)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// One part of the target's light, drawn on a canvas so its rectangle can glide from zone to zone. The grooves are
/// the rectangle's sides that are not the glass's own edge.
private struct TargetLight: View, Animatable {
    enum Part { case steady, bloom }

    var rect: CGRect
    let glass: CGRect
    let glassRadius: CGFloat
    let tint: Color
    let part: Part

    nonisolated var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(AnimatablePair(rect.minX, rect.minY), AnimatablePair(rect.width, rect.height)) }
        set {
            rect = CGRect(x: newValue.first.first, y: newValue.first.second, width: newValue.second.first, height: newValue.second.second)
        }
    }

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, _ in
            context.clip(to: Path(roundedRect: glass, cornerRadius: glassRadius, style: .continuous))
            let grooves = grooves
            switch part {
            case .steady:
                context.fill(Path(rect), with: .color(tint.opacity(0.2)))
                context.stroke(grooves, with: .color(tint.opacity(0.95)), lineWidth: 1)
            case .bloom:
                context.drawLayer { glow in
                    glow.addFilter(.blur(radius: 4))
                    glow.stroke(grooves, with: .color(tint.opacity(0.6)), lineWidth: 4)
                }
            }
        }
    }

    private var grooves: Path {
        let near: CGFloat = 0.5
        var path = Path()
        func side(_ a: CGPoint, _ b: CGPoint) {
            path.move(to: a)
            path.addLine(to: b)
        }
        if rect.minY > glass.minY + near { side(CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY)) }
        if rect.maxY < glass.maxY - near { side(CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)) }
        if rect.minX > glass.minX + near { side(CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY)) }
        if rect.maxX < glass.maxX - near { side(CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY)) }
        return path
    }
}
