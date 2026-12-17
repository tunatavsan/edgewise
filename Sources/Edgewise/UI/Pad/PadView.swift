import EdgewiseCore
import SwiftUI

/// The trackpad as the window shows it: the slab, the live fingers on its glass, and, where asked, hover, selection,
/// draggable boundaries and a calibration target. The caller decides the width; the height follows the real
/// proportions of the trackpad in use.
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

    var height: CGFloat { width * CGFloat(surface.heightMillimetres / surface.widthMillimetres) }

    var body: some View {
        let layout = PadLayout(settings: settings, surface: surface)
        let geometry = PadGeometry(size: CGSize(width: width, height: height), surface: surface)
        let glass = geometry.glass
        ZStack(alignment: .topLeading) {
            PadSlab(
                settings: settings, surface: surface, emphasis: emphasis, showsMarks: showsMarks,
                dimmed: !settings.enabled && target == nil)
            LiveContacts(
                live: live, layout: layout, categories: ZoneLook.categories(settings),
                cornerRadius: geometry.glassRadius, lightsZones: settings.enabled || target != nil,
                onTouchedZone: onTouchedZone
            )
            .frame(width: glass.width, height: glass.height)
            .offset(x: glass.minX, y: glass.minY)
            .allowsHitTesting(false)
            if let target, let rect = layout.reach(of: target) {
                TargetPulse(
                    frame: geometry.rect(rect), tint: ZoneLook.make(target, settings: settings).category.tint,
                    glass: glass, glassRadius: geometry.glassRadius
                )
                .id(target)
                .allowsHitTesting(false)
            }
            if selectable {
                hitLayer(layout: layout, geometry: geometry)
            }
            if showsHandles, let selection {
                ForEach(selection.handles, id: \.self) { handle in
                    handleView(handle, layout: layout, geometry: geometry, tint: ZoneLook.make(selection, settings: settings).category.tint)
                }
            }
        }
        .frame(width: width, height: height)
    }

    private var emphasis: [PadZone: ZoneEmphasis] {
        var result: [PadZone: ZoneEmphasis] = [:]
        if let hovered, selectable { result[hovered] = .hover }
        if let selection { result[selection] = .selected }
        if let target { result[target] = .target }
        return result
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
        return layout.zone(at: PadLayout.normalised(local, in: glass.size))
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
                        .padding(.horizontal, Theme.Space.one)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(.background))
                        .overlay(Capsule().strokeBorder(Ground.hairline, lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
                        .fixedSize()
                        .offset(y: -30)
                        .transition(.opacity)
                }
            }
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
        .animation(Motion.quick, value: active)
    }
}

/// Calibration's target: the zone's outline breathing in its hue.
private struct TargetPulse: View {
    let frame: CGRect
    let tint: Color
    let glass: CGRect
    let glassRadius: CGFloat
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // A breath of light over the zone the slab already lights: no box, the glass itself glows.
        let shape = Rectangle().path(in: frame)
        let ring = ZStack {
            shape.fill(tint.opacity(0.12))
            shape.stroke(tint.opacity(0.4), lineWidth: 6).blur(radius: 6)
        }
        .frame(width: glass.maxX + glass.minX, height: glass.maxY + glass.minY, alignment: .topLeading)
        .mask {
            RoundedRectangle(cornerRadius: glassRadius, style: .continuous)
                .frame(width: glass.width, height: glass.height)
                .offset(x: glass.minX, y: glass.minY)
                .frame(width: glass.maxX + glass.minX, height: glass.maxY + glass.minY, alignment: .topLeading)
        }
        if isSnapshot || reduceMotion {
            ring
        } else {
            ring.phaseAnimator([false, true]) { content, bright in
                content.opacity(bright ? 1 : 0.35)
            } animation: { _ in
                .easeInOut(duration: 0.85)
            }
        }
    }
}
