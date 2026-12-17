import EdgewiseCore
import SwiftUI

/// How a zone looks: its tint, glyph and words, from what it is set to do.
struct ZoneLook: Equatable {
    struct Part: Equatable {
        var symbol: String
        var title: String
    }

    var category: ActionCategory
    var symbol: String
    var title: String
    /// A quieter second line ("2×" for a double tap, "Rest, then slide").
    var note: String?
    /// False when the zone is turned off; it is drawn dashed and grey.
    var active: Bool
    /// The flick zone shows both directions.
    var pair: (left: Part, right: Part)?
    /// An app's icon replaces the glyph for an Open app action.
    var appBundleID: String?

    static func == (a: ZoneLook, b: ZoneLook) -> Bool {
        a.category == b.category && a.symbol == b.symbol && a.title == b.title && a.note == b.note
            && a.active == b.active && a.pair?.left == b.pair?.left && a.pair?.right == b.pair?.right
            && a.appBundleID == b.appBundleID
    }

    @MainActor static func make(_ zone: PadZone, settings: EdgewiseSettings) -> ZoneLook {
        let skip = settings.media.skipSeconds
        func action(_ trigger: Trigger, active: Bool, note: String? = nil) -> ZoneLook {
            let action = settings.bindings[trigger]
            var bundleID: String?
            if case .openApp(let id) = action { bundleID = id }
            let isOn = active && action != .none
            return ZoneLook(
                category: isOn ? ActionStyle.category(action) : .none,
                symbol: isOn ? ActionStyle.symbol(action, skipSeconds: skip) : "minus",
                title: active ? ActionStyle.shortTitle(action, skipSeconds: skip) : "Off", note: note, active: isOn,
                appBundleID: isOn ? bundleID : nil)
        }
        switch zone {
        case .edge(let edge):
            let edgeAction = settings.edges.action(for: edge)
            return ZoneLook(
                category: edgeAction.category, symbol: edgeAction.symbol, title: edgeAction.title, note: nil,
                active: edgeAction != .off)
        case .bottom(let bottom):
            return action(bottom.trigger, active: settings.bottom.taps)
        case .flick:
            let left = settings.bindings[.bottomFlickLeft], right = settings.bindings[.bottomFlickRight]
            let on = settings.bottom.flicks && (left != .none || right != .none)
            let category = [left, right].map(ActionStyle.category).first { $0 != .none } ?? .none
            return ZoneLook(
                category: on ? category : .none, symbol: on ? "arrow.left.and.right" : "minus",
                title: on ? "Flick" : "Off", note: nil, active: on,
                pair: on
                    ? (
                        Part(symbol: ActionStyle.symbol(left, skipSeconds: skip),
                            title: ActionStyle.shortTitle(left, skipSeconds: skip)),
                        Part(symbol: ActionStyle.symbol(right, skipSeconds: skip),
                            title: ActionStyle.shortTitle(right, skipSeconds: skip))
                    ) : nil)
        case .top:
            let mode = settings.top.mode
            return ZoneLook(
                category: mode == .off ? .none : .navigation, symbol: mode.symbol, title: mode.title,
                note: mode == .off ? nil : "Rest, then slide", active: mode != .off)
        case .corner(let corner):
            return action(corner.trigger, active: settings.corners.enabled, note: "2×")
        }
    }

    @MainActor static func categories(_ settings: EdgewiseSettings) -> [PadZone: ActionCategory] {
        Dictionary(uniqueKeysWithValues: PadZone.all.map { ($0, make($0, settings: settings).category) })
    }
}

/// The trackpad drawn to scale with every zone tinted by what it does. `.live` adds the fingers and the edge levels;
/// `.map` adds selection and draggable boundaries.
struct TrackpadDrawing: View {
    enum Style { case live, map }

    let settings: EdgewiseSettings
    let surface: Surface
    let style: Style
    var levels: LevelReadout?
    var live: LiveTouches?
    var selection: PadZone?
    var onSelect: ((PadZone) -> Void)?
    /// A boundary moved to a normalised point; `ended` when the finger lifts.
    var onDrag: ((PadHandle, CGPoint, _ ended: Bool) -> Void)?

    @State private var hoveredZone: PadZone?
    @State private var hoveredHandle: PadHandle?
    @State private var draggingHandle: PadHandle?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let space = "trackpad"

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let layout = PadLayout(settings: settings, surface: surface)
            let radius = min(size.width, size.height) * 0.07
            ZStack(alignment: .topLeading) {
                PadSurface(radius: radius)
                ForEach(PadZone.all) { zone in
                    tile(zone, layout: layout, size: size, radius: radius)
                }
                pointerCaption(layout: layout, size: size)
                if style == .live, let live {
                    LiveFingers(live: live, layout: layout, categories: ZoneLook.categories(settings))
                        .frame(width: size.width, height: size.height)
                        .allowsHitTesting(false)
                }
                if style == .map {
                    ForEach(PadHandle.allCases, id: \.self) { handle in
                        handleView(handle, layout: layout, size: size)
                    }
                }
                if !settings.enabled { pausedBadge.frame(width: size.width, height: size.height) }
            }
            .frame(width: size.width, height: size.height)
            .coordinateSpace(.named(Self.space))
        }
        .aspectRatio(surface.widthMillimetres / surface.heightMillimetres, contentMode: .fit)
        .background { if style == .live { EdgeGlow(settings: settings) } }
        .animation(Motion.adaptive(Motion.select, reduceMotion: reduceMotion), value: selection)
        .animation(Motion.adaptive(Motion.quick, reduceMotion: reduceMotion), value: settings)
    }

    // MARK: Tiles

    private func tile(_ zone: PadZone, layout: PadLayout, size: CGSize, radius: CGFloat) -> some View {
        let cell = layout.rects[zone] ?? .zero
        let frame = Self.tileFrame(cell, in: size)
        let look = ZoneLook.make(zone, settings: settings)
        let tile = ZoneTile(
            zone: zone, look: look, size: frame.size, radii: Self.radii(for: cell, frame: frame, padRadius: radius),
            level: style == .live ? level(for: zone) : nil, selected: selection == zone,
            hovered: hoveredZone == zone && onSelect != nil)
        return Group {
            if let onSelect {
                Button { onSelect(zone) } label: { tile }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside { hoveredZone = zone } else if hoveredZone == zone { hoveredZone = nil }
                    }
                    .accessibilityLabel("\(zone.title): \(look.active ? look.title : "Off")")
                    .accessibilityAddTraits(selection == zone ? .isSelected : [])
            } else {
                tile.accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(zone.title): \(look.active ? look.title : "Off")")
            }
        }
        .frame(width: frame.width, height: frame.height)
        .offset(x: frame.minX, y: frame.minY)
        .opacity(frame.width < 4 || frame.height < 4 ? 0 : 1)
    }

    private func level(for zone: PadZone) -> Double? {
        guard case .edge(let edge) = zone, let levels else { return nil }
        switch settings.edges.action(for: edge) {
        case .volume: return levels.muted ? 0 : levels.volume
        case .brightness: return levels.brightness
        case .off: return nil
        }
    }

    /// Zones sit a little inside the pad's rim and apart from each other, like tiles.
    static func tileFrame(_ cell: CGRect, in size: CGSize) -> CGRect {
        let rim = max(4, size.width * 0.009), gap: CGFloat = 2
        let rect = PadLayout.viewRect(cell, in: size)
        let left = cell.minX < 0.001 ? rim : gap, right = cell.maxX > 0.999 ? rim : gap
        let top = cell.maxY > 0.999 ? rim : gap, bottom = cell.minY < 0.001 ? rim : gap
        return CGRect(
            x: rect.minX + left, y: rect.minY + top, width: max(0, rect.width - left - right),
            height: max(0, rect.height - top - bottom))
    }

    /// Corners that sit in a corner of the pad follow its curve; the others are small.
    static func radii(for cell: CGRect, frame: CGRect, padRadius: CGFloat) -> RectangleCornerRadii {
        let inner = min(7, min(frame.width, frame.height) / 3)
        let outer = max(inner, padRadius - 5)
        let left = cell.minX < 0.001, right = cell.maxX > 0.999, top = cell.maxY > 0.999, bottom = cell.minY < 0.001
        return RectangleCornerRadii(
            topLeading: left && top ? outer : inner, bottomLeading: left && bottom ? outer : inner,
            bottomTrailing: right && bottom ? outer : inner, topTrailing: right && top ? outer : inner)
    }

    private func pointerCaption(layout: PadLayout, size: CGSize) -> some View {
        let rect = PadLayout.viewRect(layout.pointerArea, in: size)
        return Text("Pointer and clicks as usual")
            .font(Design.Typeface.caption)
            .foregroundStyle(.tertiary)
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .opacity(rect.height > 40 && rect.width > 160 ? 1 : 0)
            .allowsHitTesting(false)
    }

    private var pausedBadge: some View {
        Label("Paused", systemImage: "pause.fill")
            .font(Design.Typeface.captionStrong)
            .padding(.horizontal, Design.Space.m)
            .padding(.vertical, Design.Space.xs + 2)
            .edgewiseGlass(in: Capsule())
    }

    // MARK: Handles

    private func handleView(_ handle: PadHandle, layout: PadLayout, size: CGSize) -> some View {
        let point = PadLayout.viewPoint(layout.handles[handle] ?? .zero, in: size)
        let millimetres = PadLayout.millimetres(of: handle, in: settings, surface: surface)
        let active = hoveredHandle == handle || draggingHandle == handle
        let showsLabel = active || relevantHandles.contains(handle)
        let enabled = isEnabled(handle)
        return BoundaryHandle(
            kind: Self.kind(of: handle), label: "\(PadLayout.label(of: handle)) \(Format.millimetres(millimetres))",
            labelSide: Self.labelSide(of: handle), active: active, showsLabel: showsLabel && enabled
        )
        .position(point)
        .opacity(enabled ? 1 : 0)
        .allowsHitTesting(enabled)
        .onHover { inside in
            if inside { hoveredHandle = handle } else if hoveredHandle == handle { hoveredHandle = nil }
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                .onChanged { value in
                    draggingHandle = handle
                    onDrag?(handle, Self.normalised(value.location, in: size), false)
                }
                .onEnded { value in
                    draggingHandle = nil
                    onDrag?(handle, Self.normalised(value.location, in: size), true)
                }
        )
        .accessibilityLabel(PadLayout.label(of: handle))
        .accessibilityValue(Format.millimetres(millimetres))
    }

    /// The boundaries that matter for the selected zone show their measure without hovering.
    private var relevantHandles: Set<PadHandle> {
        switch selection {
        case .bottom: [.stripHeight, .middleRight]
        case .flick: [.flickZone]
        case .top: [.topBand]
        case .corner(.topLeft): [.cornerLeft]
        case .corner(.topRight): [.cornerRight]
        default: []
        }
    }

    private func isEnabled(_ handle: PadHandle) -> Bool {
        switch handle {
        case .cornerLeft, .cornerRight: settings.corners.enabled
        case .topBand: settings.top.mode != .off
        default: true
        }
    }

    static func kind(of handle: PadHandle) -> BoundaryHandle.Kind {
        switch handle {
        case .stripHeight, .flickZone, .topBand: .horizontal
        case .middleLeft, .middleRight: .vertical
        case .cornerLeft, .cornerRight: .corner
        }
    }

    static func labelSide(of handle: PadHandle) -> BoundaryHandle.LabelSide {
        switch handle {
        // The strip's label goes left: the middle width label sits above the right middle handle.
        case .stripHeight: .leading
        case .flickZone, .topBand: .trailing
        case .middleLeft, .middleRight: .above
        case .cornerLeft: .belowTrailing
        case .cornerRight: .belowLeading
        }
    }

    static func normalised(_ location: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(
            x: min(max(location.x / max(size.width, 1), 0), 1), y: min(max(1 - location.y / max(size.height, 1), 0), 1))
    }
}

// MARK: - Pieces

/// The pad itself: aluminium in light, graphite in dark, with a lit rim and a soft shadow.
private struct PadSurface: View {
    let radius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape
            .fill(LinearGradient(colors: [Palette.padTop, Palette.padBottom], startPoint: .top, endPoint: .bottom))
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Palette.padHighlight, Palette.padStroke], startPoint: .top, endPoint: .bottom),
                    lineWidth: 1)
            )
            .overlay(shape.inset(by: 0.5).strokeBorder(Palette.padStroke, lineWidth: 0.5))
            .shadow(color: Palette.padShadow, radius: 22, y: 10)
            .shadow(color: Palette.padShadow.opacity(0.5), radius: 2, y: 1)
    }
}

/// Light from the two side edges spilling onto the page, in the colours of what they control.
private struct EdgeGlow: View {
    let settings: EdgewiseSettings

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                glow(settings.edges.left.category, at: CGPoint(x: 0, y: size.height * 0.5), size: size)
                glow(settings.edges.right.category, at: CGPoint(x: size.width, y: size.height * 0.5), size: size)
            }
        }
        .allowsHitTesting(false)
    }

    private func glow(_ category: ActionCategory, at point: CGPoint, size: CGSize) -> some View {
        let diameter = size.height * 1.3
        return Ellipse()
            .fill(
                RadialGradient(
                    colors: [category.tint.opacity(category == .none ? 0 : 0.16), .clear], center: .center,
                    startRadius: 0, endRadius: diameter / 2)
            )
            .frame(width: diameter * 0.75, height: diameter)
            .position(point)
    }
}

/// One zone of the drawing.
private struct ZoneTile: View {
    let zone: PadZone
    let look: ZoneLook
    let size: CGSize
    let radii: RectangleCornerRadii
    var level: Double?
    var selected: Bool
    var hovered: Bool

    var body: some View {
        let shape = UnevenRoundedRectangle(cornerRadii: radii, style: .continuous)
        let tint = look.category.tint
        ZStack {
            shape.fill(look.active ? tint.opacity(selected ? 0.24 : hovered ? 0.2 : 0.13) : Color.clear)
            if let level, look.active {
                levelFill(level, tint: tint).clipShape(shape)
            }
            content(tint: tint)
        }
        .overlay {
            shape.strokeBorder(
                look.active ? tint.opacity(selected ? 1 : 0.32) : Palette.neutral.opacity(hovered || selected ? 0.8 : 0.4),
                style: StrokeStyle(lineWidth: selected ? 2 : 1, dash: look.active ? [] : [4, 3]))
        }
        .shadow(color: selected && look.active ? tint.opacity(0.45) : .clear, radius: 10)
        .contentShape(shape)
    }

    private func levelFill(_ level: Double, tint: Color) -> some View {
        let clamped = min(max(level, 0), 1)
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            ZStack(alignment: .top) {
                LinearGradient(colors: [tint.opacity(0.34), tint.opacity(0.16)], startPoint: .top, endPoint: .bottom)
                tint.frame(height: 2)
            }
            .frame(height: size.height * clamped)
        }
        .animation(Motion.level, value: clamped)
    }

    @ViewBuilder private func content(tint: Color) -> some View {
        let glyphStyle: AnyShapeStyle = look.active ? AnyShapeStyle(tint) : AnyShapeStyle(.tertiary)
        let titleStyle: AnyShapeStyle = look.active ? AnyShapeStyle(.primary.opacity(0.85)) : AnyShapeStyle(.tertiary)
        let glyphSize = min(17, max(11, min(size.width, size.height) * 0.3))
        let roomForText = size.height >= 34 && size.width >= 60
        switch zone {
        case .edge:
            VStack {
                glyph(look.symbol, size: min(15, size.width * 0.36)).foregroundStyle(glyphStyle)
                    .padding(.top, Design.Space.s + 2)
                Spacer(minLength: 0)
            }
        case .flick:
            if let pair = look.pair {
                HStack(spacing: Design.Space.s) {
                    part(pair.left, glyphSize: glyphSize, glyphStyle: glyphStyle, titleStyle: titleStyle)
                    Spacer(minLength: Design.Space.s)
                    Image(systemName: "arrow.left.and.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tint.opacity(0.6))
                    Spacer(minLength: Design.Space.s)
                    part(pair.right, glyphSize: glyphSize, glyphStyle: glyphStyle, titleStyle: titleStyle)
                }
                .padding(.horizontal, Design.Space.m)
            } else {
                offLabel(titleStyle: titleStyle)
            }
        case .top:
            HStack(spacing: Design.Space.s - 2) {
                glyph(look.symbol, size: glyphSize).foregroundStyle(glyphStyle)
                if size.width > 120 {
                    Text(look.title).font(Design.Typeface.tile).foregroundStyle(titleStyle)
                }
                if let note = look.note, size.width > 240 {
                    Text(note).font(Design.Typeface.caption).foregroundStyle(.tertiary)
                }
            }
            .lineLimit(1)
        case .corner:
            VStack(spacing: 3) {
                icon(glyphSize: glyphSize, glyphStyle: glyphStyle)
                if let note = look.note, look.active, size.height > 36 {
                    Text(note).font(Design.Typeface.badge).foregroundStyle(tint)
                }
            }
        case .bottom:
            if roomForText {
                VStack(spacing: 3) {
                    icon(glyphSize: glyphSize, glyphStyle: glyphStyle)
                    Text(look.title)
                        .font(Design.Typeface.tile)
                        .foregroundStyle(titleStyle)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, Design.Space.xs)
                }
            } else {
                icon(glyphSize: glyphSize, glyphStyle: glyphStyle)
            }
        }
    }

    @ViewBuilder private func icon(glyphSize: CGFloat, glyphStyle: AnyShapeStyle) -> some View {
        if let bundleID = look.appBundleID, let image = AppLookup.icon(for: bundleID) {
            Image(nsImage: image).resizable().frame(width: glyphSize + 4, height: glyphSize + 4)
        } else {
            glyph(look.symbol, size: glyphSize).foregroundStyle(glyphStyle)
        }
    }

    private func glyph(_ name: String, size: CGFloat) -> some View {
        Image(systemName: name).font(.system(size: size, weight: .semibold)).symbolRenderingMode(.hierarchical)
    }

    private func part(_ part: ZoneLook.Part, glyphSize: CGFloat, glyphStyle: AnyShapeStyle, titleStyle: AnyShapeStyle)
        -> some View
    {
        HStack(spacing: 5) {
            glyph(part.symbol, size: glyphSize * 0.85).foregroundStyle(glyphStyle)
            if size.width > 300 {
                Text(part.title).font(Design.Typeface.tile).foregroundStyle(titleStyle).lineLimit(1)
            }
        }
    }

    private func offLabel(titleStyle: AnyShapeStyle) -> some View {
        Text("Off").font(Design.Typeface.tile).foregroundStyle(titleStyle)
    }
}

/// A draggable boundary: a small pill on the line it moves, with its measure beside it.
struct BoundaryHandle: View {
    enum Kind { case horizontal, vertical, corner }
    enum LabelSide { case leading, trailing, above, belowTrailing, belowLeading }

    let kind: Kind
    let label: String
    let labelSide: LabelSide
    let active: Bool
    let showsLabel: Bool

    var body: some View {
        knob
            .frame(width: hitSize.width, height: hitSize.height)
            .contentShape(Rectangle())
            .overlay(alignment: overlayAlignment) {
                if showsLabel {
                    Text(label)
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(.background))
                        .overlay(Capsule().strokeBorder(Palette.groupStroke, lineWidth: 1))
                        .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
                        .fixedSize()
                        .offset(labelOffset)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .pointerStyle(pointer)
            .animation(Motion.quick, value: active)
            .animation(Motion.quick, value: showsLabel)
    }

    private var knob: some View {
        let fill = active ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.white)
        return Group {
            switch kind {
            case .horizontal: Capsule().fill(fill).frame(width: 30, height: 6)
            case .vertical: Capsule().fill(fill).frame(width: 6, height: 22)
            case .corner: Circle().fill(fill).frame(width: 11, height: 11)
            }
        }
        .overlay {
            switch kind {
            case .corner: Circle().strokeBorder(.black.opacity(0.22), lineWidth: 0.5)
            default: Capsule().strokeBorder(.black.opacity(0.22), lineWidth: 0.5)
            }
        }
        .shadow(color: .black.opacity(0.25), radius: 2.5, y: 1)
        .scaleEffect(active ? 1.15 : 1)
    }

    private var hitSize: CGSize {
        switch kind {
        case .horizontal: CGSize(width: 44, height: 18)
        case .vertical: CGSize(width: 18, height: 32)
        case .corner: CGSize(width: 22, height: 22)
        }
    }

    private var overlayAlignment: Alignment {
        switch labelSide {
        case .leading: .trailing
        case .trailing: .leading
        case .above: .top
        case .belowTrailing: .topLeading
        case .belowLeading: .topTrailing
        }
    }

    private var labelOffset: CGSize {
        switch labelSide {
        case .leading: CGSize(width: -(hitSize.width + 2), height: 0)
        case .trailing: CGSize(width: hitSize.width + 2, height: 0)
        case .above: CGSize(width: 0, height: -24)
        case .belowTrailing: CGSize(width: 18, height: 20)
        case .belowLeading: CGSize(width: -18, height: 20)
        }
    }

    private var pointer: PointerStyle {
        switch kind {
        case .horizontal: .rowResize
        case .vertical: .columnResize
        case .corner: .frameResize(position: labelSide == .belowTrailing ? .bottomTrailing : .bottomLeading)
        }
    }
}
