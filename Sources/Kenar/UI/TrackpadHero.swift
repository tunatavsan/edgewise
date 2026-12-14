import KenarCore
import SwiftUI

// MARK: - Fingers

/// The smoothed state of every finger on the trackpad, kept outside SwiftUI's state so the canvas can advance it
/// every display frame without invalidating any view.
final class FingerField: @unchecked Sendable {
    struct Finger {
        var position: CGPoint
        var size: Double
        var lifted: Double?
        var trail: [(point: CGPoint, time: Double)]
    }

    struct Ripple {
        var position: CGPoint
        var start: Double
    }

    var fingers: [Int: Finger] = [:]
    var ripples: [Ripple] = []
    var lastLift: CGPoint?
    var lastTime = 0.0

    /// Whether anything still moves or fades, so the timeline has to keep running.
    var active: Bool { !fingers.isEmpty || !ripples.isEmpty }

    static let afterglow = 0.35
    static let rippleDuration = 0.7

    func update(_ contacts: [Contact], now: Double, dt: Double, trailLength: Double, afterglow: Double) {
        // Critically damped follow with a ~12 ms time constant: hides report jitter without adding visible lag.
        let follow = dt > 0 ? 1 - exp(-dt / 0.012) : 0
        var seen = Set<Int>()
        for contact in contacts {
            seen.insert(contact.id)
            let target = CGPoint(x: contact.x, y: contact.y)
            var finger = fingers[contact.id] ?? Finger(position: target, size: contact.size, lifted: nil, trail: [])
            finger.position.x += (target.x - finger.position.x) * follow
            finger.position.y += (target.y - finger.position.y) * follow
            finger.size = contact.size
            finger.lifted = nil
            finger.trail.append((finger.position, now))
            finger.trail.removeAll { now - $0.time > trailLength }
            fingers[contact.id] = finger
        }
        for (id, finger) in fingers where !seen.contains(id) {
            var next = finger
            if next.lifted == nil {
                next.lifted = now
                lastLift = next.position
            }
            if now - (next.lifted ?? now) > afterglow {
                fingers[id] = nil
            } else {
                next.trail.removeAll { now - $0.time > trailLength }
                fingers[id] = next
            }
        }
        ripples.removeAll { now - $0.start > Self.rippleDuration }
    }

    func addRipple(now: Double) {
        ripples.append(Ripple(position: lastLift ?? CGPoint(x: 0.5, y: 0.5), start: now))
    }
}

/// Draws the fingers: a soft bloom, a bright core, a fading trail and a short afterglow after lifting. Redraws on
/// the display's own clock (up to 120 Hz) while something is touching, and sleeps otherwise.
struct LiveFingers: View {
    let engine: Engine
    let band: Double
    let leftAccent: Color
    let rightAccent: Color
    /// Increments when a calibration touch counts; the field answers with a ripple.
    var pulse = 0

    @State private var field = FingerField()
    @State private var paused = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let base = dark ? Color.white : Color(hex: 0x2A3B55)
        let field = field
        let engine = engine
        let reduceMotion = reduceMotion
        let band = band
        let accents = (leftAccent, rightAccent)
        return TimelineView(.animation(paused: paused)) { timeline in
            Canvas { context, size in
                let now = timeline.date.timeIntervalSinceReferenceDate
                let dt = min(max(now - field.lastTime, 0), 0.05)
                field.lastTime = now
                field.update(
                    engine.liveContacts, now: now, dt: dt, trailLength: reduceMotion ? 0.1 : 0.5,
                    afterglow: reduceMotion ? 0.1 : FingerField.afterglow)
                draw(
                    &context, size: size, now: now, field: field, band: band, base: base, dark: dark,
                    accents: accents, reduceMotion: reduceMotion)
            }
        }
        .allowsHitTesting(false)
        .task {
            // Wakes the timeline on the first touch and lets it sleep when everything has faded out.
            while !Task.isCancelled {
                let busy = field.active || !engine.liveContacts.isEmpty
                if busy == paused { paused = !busy }
                try? await Task.sleep(for: .milliseconds(busy ? 250 : 40))
            }
        }
        .onChange(of: pulse) { old, new in
            guard !reduceMotion, new > old else { return }
            field.addRipple(now: Date().timeIntervalSinceReferenceDate)
            paused = false
        }
    }

    private func draw(
        _ context: inout GraphicsContext, size: CGSize, now: Double, field: FingerField, band: Double, base: Color,
        dark: Bool, accents: (Color, Color), reduceMotion: Bool
    ) {
        func point(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height) }
        context.drawLayer { layer in
            if dark { layer.blendMode = .plusLighter }
            for ripple in field.ripples {
                let progress = (now - ripple.start) / FingerField.rippleDuration
                let radius = 8 + progress * 46
                let center = point(ripple.position)
                let ring = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                layer.stroke(ring, with: .color(base.opacity(0.7 * (1 - progress))), lineWidth: 2)
            }
            for finger in field.fingers.values {
                let fade = finger.lifted.map { max(0, 1 - (now - $0) / FingerField.afterglow) } ?? 1
                let center = point(finger.position)
                let radius = 9 + min(finger.size, 4) * 5
                let inBand = finger.position.x < band || finger.position.x > 1 - band
                let tint: Color =
                    finger.size > 1.1 ? Theme.palm : (inBand ? (finger.position.x < 0.5 ? accents.0 : accents.1) : base)
                for (a, b) in zip(finger.trail, finger.trail.dropFirst()) {
                    var path = Path()
                    path.move(to: point(a.point))
                    path.addLine(to: point(b.point))
                    let age = max(0, 1 - (now - b.time) / 0.5)
                    layer.stroke(path, with: .color(tint.opacity(0.5 * age * fade)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
                let bloom = Path(ellipseIn: CGRect(x: center.x - radius * 2.2, y: center.y - radius * 2.2, width: radius * 4.4, height: radius * 4.4))
                layer.fill(
                    bloom,
                    with: .radialGradient(
                        Gradient(colors: [tint.opacity(0.55 * fade), tint.opacity(0)]), center: center, startRadius: 0,
                        endRadius: radius * 2.2))
                let core = Path(ellipseIn: CGRect(x: center.x - radius * 0.5, y: center.y - radius * 0.5, width: radius, height: radius))
                layer.fill(core, with: .color((dark ? Color.white : tint).opacity(0.9 * fade)))
            }
        }
    }
}

// MARK: - Edge band

/// One edge band: glass with the action's tint, ticks that mirror the haptic detents, and a fill rising to the
/// current level. The glass itself never changes while sliding; only overlays animate.
struct EdgeBand: View {
    let action: EdgeAction
    let level: Double?
    let side: KenarCore.Edge
    let radius: CGFloat
    var engaged = false
    var dimmed = false
    var breathing = false
    @State private var breathe = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tint = Theme.accent(action)
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: side == .left ? radius : 0, bottomLeadingRadius: side == .left ? radius : 0,
            bottomTrailingRadius: side == .right ? radius : 0, topTrailingRadius: side == .right ? radius : 0,
            style: .continuous)
        shape
            .fill(.clear)
            .kenarGlass(.regular.tint(tint.opacity(0.22)), in: shape)
            .overlay { shape.fill(tint.opacity(engaged ? 0.34 : (breathe ? 0.26 : 0.12))) }
            .overlay(alignment: .bottom) {
                GeometryReader { proxy in
                    Rectangle().fill(tint.opacity(0.30))
                        .frame(height: proxy.size.height * min(max(level ?? 0, 0), 1))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .animation(Motion.live, value: level)
                }
                .clipShape(shape)
            }
            .overlay { ticks(tint: tint) }
            .overlay {
                Image(systemName: action.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.8))
                    .symbolEffect(.pulse, isActive: engaged && !reduceMotion)
            }
            .opacity(dimmed ? 0.35 : 1)
            .animation(.easeOut(duration: engaged ? 0.12 : 0.45), value: engaged)
            .animation(Motion.snappy, value: dimmed)
            .onAppear {
                guard breathing, !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { breathe = true }
            }
            .accessibilityHidden(true)
    }

    /// Ten ticks on the inner edge, one per tenth of the height.
    private func ticks(tint: Color) -> some View {
        Canvas { context, size in
            for index in 1..<10 {
                let y = size.height * CGFloat(index) / 10
                let length: CGFloat = index == 5 ? 7 : 4
                let x0 = side == .left ? size.width - length : 0
                let rect = CGRect(x: x0, y: y - 0.5, width: length, height: 1)
                context.fill(Path(rect), with: .color(.primary.opacity(0.28)))
            }
        }
    }
}

// MARK: - Slab

/// The trackpad drawn to scale: a glass slab with edge bands, the live fingers and optional guidance.
struct TrackpadSlab: View {
    let engine: Engine
    let surface: Surface
    let band: Double
    let left: EdgeAction
    let right: EdgeAction
    var leftLevel: Double?
    var rightLevel: Double?
    var engaged: KenarCore.Edge?
    /// Emphasises one band and fades the other, for calibration steps.
    var focus: KenarCore.Edge?
    /// Shows a looping ghost finger sliding along this edge.
    var ghost: KenarCore.Edge?
    /// Emphasises a strip this share of the height along the top edge (the seek's place) and fades the side bands.
    var topStrip: Double?
    /// Emphasises a zone this share of the height along the bottom edge (the flick's place) and fades the sides.
    var bottomStrip: Double?
    /// Marks the top seek strip and the bottom flick zone without fading the sides, each with a handle to drag
    /// its inner edge: the user sets them with a finger on the trackpad to see where it lands.
    var zones: ZoneEdit?
    var pulse = 0
    var dimmed = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let radius = width * 0.045
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            ZStack {
                shape.fill(.clear)
                    .kenarGlass(.clear, in: shape)
                    .shadow(color: .black.opacity(scheme == .dark ? 0.28 : 0.12), radius: 18, y: 10)
                shape.fill(
                    LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .top, endPoint: .center))
                HStack(spacing: 0) {
                    EdgeBand(
                        action: left, level: leftLevel, side: .left, radius: radius, engaged: engaged == .left,
                        dimmed: (focus != nil && focus != .left) || topStrip != nil || bottomStrip != nil,
                        breathing: focus == .left)
                        .frame(width: width * band)
                        .opacity(left == .off ? 0 : 1)
                    Spacer(minLength: 0)
                    EdgeBand(
                        action: right, level: rightLevel, side: .right, radius: radius, engaged: engaged == .right,
                        dimmed: (focus != nil && focus != .right) || topStrip != nil || bottomStrip != nil,
                        breathing: focus == .right)
                        .frame(width: width * band)
                        .opacity(right == .off ? 0 : 1)
                }
                .clipShape(shape)
                if let topStrip {
                    VStack(spacing: 0) {
                        TopStrip().frame(height: proxy.size.height * topStrip)
                        Spacer(minLength: 0)
                    }
                    .clipShape(shape)
                    .transition(.opacity)
                }
                if let bottomStrip {
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        TopStrip(fromTop: false).frame(height: proxy.size.height * bottomStrip)
                    }
                    .clipShape(shape)
                    .transition(.opacity)
                }
                if let zones {
                    VStack(spacing: 0) {
                        if let top = zones.top {
                            ZoneBand(fromTop: true).frame(height: proxy.size.height * top.wrappedValue)
                        }
                        Spacer(minLength: 0)
                        if let bottom = zones.bottom {
                            ZoneBand(fromTop: false).frame(height: proxy.size.height * bottom.wrappedValue)
                        }
                    }
                    .padding(.horizontal, width * band)
                    .clipShape(shape)
                }
                LiveFingers(
                    engine: engine, band: band, leftAccent: Theme.accent(left), rightAccent: Theme.accent(right),
                    pulse: pulse)
                    .clipShape(shape)
                if let ghost {
                    GhostFinger(edge: ghost, band: band, size: proxy.size)
                }
                if let zones {
                    ZoneHandles(zones: zones, size: proxy.size, inset: width * band)
                }
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(scheme == .dark ? 0.5 : 0.8), .white.opacity(0.04)],
                        startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 0.75)
            }
            .saturation(dimmed ? 0.2 : 1)
            .animation(Motion.smooth, value: dimmed)
        }
        .aspectRatio(surface.widthMillimetres / surface.heightMillimetres, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live trackpad view")
    }
}

/// The strip along the top edge where a sideways slide seeks, or along the bottom where a flick skips: a soft band
/// that breathes, with arrows either way.
private struct TopStrip: View {
    var fromTop = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lit = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.accentColor.opacity(lit ? 0.42 : 0.26), Color.accentColor.opacity(0.06)],
                startPoint: fromTop ? .top : .bottom, endPoint: fromTop ? .bottom : .top)
            Image(systemName: fromTop ? "arrow.left.and.right" : "forward.end.alt")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { lit = true }
        }
    }
}

/// The two zones the user can set on the trackpad drawing, as shares of the height, and their limits.
struct ZoneEdit {
    var top: Binding<Double>?
    var bottom: Binding<Double>?
    var topRange: ClosedRange<Double>
    var bottomRange: ClosedRange<Double>
    var heightMillimetres: Double
}

/// A handle on the inner edge of each zone: drag it up or down; it reads how far from its edge the zone reaches.
private struct ZoneHandles: View {
    let zones: ZoneEdit
    let size: CGSize
    let inset: CGFloat

    var body: some View {
        ZStack {
            if let top = zones.top { handle(top, fromTop: true, range: zones.topRange) }
            if let bottom = zones.bottom { handle(bottom, fromTop: false, range: zones.bottomRange) }
        }
        .frame(width: size.width, height: size.height)
        .coordinateSpace(name: "zones")
    }

    private func handle(_ value: Binding<Double>, fromTop: Bool, range: ClosedRange<Double>) -> some View {
        let y = fromTop ? size.height * value.wrappedValue : size.height * (1 - value.wrappedValue)
        let millimetres = Int((value.wrappedValue * zones.heightMillimetres).rounded())
        return HStack(spacing: 6) {
            Capsule().fill(.white.opacity(0.9)).frame(width: 26, height: 4)
            Text("\(millimetres) mm")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.85), in: Capsule())
        }
        .frame(width: size.width - inset * 2, height: 22)
        .contentShape(Rectangle())
        .position(x: size.width / 2, y: y)
        .onHover { inside in
            if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("zones")).onChanged { drag in
                let share = fromTop ? drag.location.y / size.height : 1 - drag.location.y / size.height
                let stepped = (min(max(share, range.lowerBound), range.upperBound) * 200).rounded() / 200
                if stepped != value.wrappedValue { value.wrappedValue = stepped }
            }
        )
        .accessibilityElement()
        .accessibilityLabel(fromTop ? "Seek strip" : "Flick zone")
        .accessibilityValue("\(millimetres) millimetres")
        .accessibilityAdjustableAction { direction in
            let step = 1 / zones.heightMillimetres
            let next = value.wrappedValue + (direction == .increment ? step : -step)
            value.wrappedValue = min(max(next, range.lowerBound), range.upperBound)
        }
    }
}

/// A zone along the top or bottom edge, drawn quietly: a soft band fading towards the middle, its inner edge
/// marked by a fine line, so a finger on the pad shows whether it lands inside.
private struct ZoneBand: View {
    let fromTop: Bool

    var body: some View {
        ZStack(alignment: fromTop ? .bottom : .top) {
            LinearGradient(
                colors: [Color.accentColor.opacity(0.24), Color.accentColor.opacity(0.05)],
                startPoint: fromTop ? .top : .bottom, endPoint: fromTop ? .bottom : .top)
            Rectangle().fill(Color.accentColor.opacity(0.55)).frame(height: 1)
            Image(systemName: fromTop ? "arrow.left.and.right" : "forward.end.alt")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// A finger that slides up and down an edge, showing what the step asks for.
struct GhostFinger: View {
    let edge: KenarCore.Edge
    let band: Double
    let size: CGSize
    @State private var up = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let x = edge == .left ? size.width * band / 2 : size.width - size.width * band / 2
        Group {
            if reduceMotion {
                Image(systemName: "arrow.up.and.down")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.6))
                    .position(x: x, y: size.height * 0.5)
            } else {
                ZStack {
                    Circle().fill(
                        RadialGradient(colors: [.white.opacity(0.5), .clear], center: .center, startRadius: 0, endRadius: 24))
                    Circle().fill(.white.opacity(0.85)).frame(width: 12, height: 12)
                }
                .frame(width: 48, height: 48)
                .position(x: x, y: size.height * (up ? 0.26 : 0.74))
                .onAppear {
                    withAnimation(.easeInOut(duration: 1.3).repeatForever(autoreverses: true)) { up = true }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Gauge

/// A vertical level gauge: icon, a glass capsule that fills to the level, the percentage and the device.
struct EdgeGauge: View {
    let action: EdgeAction
    let level: Double?
    var muted = false
    let caption: String
    var engaged = false
    var enabled = true

    var body: some View {
        let tint = Theme.accent(action)
        VStack(spacing: 8) {
            icon.font(.system(size: 18, weight: .medium)).foregroundStyle(tint).frame(height: 26)
            capsule(tint: tint)
            numeral
            Text(caption)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(height: 28, alignment: .top)
        }
        .frame(width: 72)
        .scaleEffect(engaged ? 1.03 : 1)
        .animation(Motion.snappy, value: engaged)
        .saturation(enabled ? 1 : 0.2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(action.label)
        .accessibilityValue(level.map { "\(Int(($0 * 100).rounded())) percent" } ?? caption)
    }

    @ViewBuilder private var icon: some View {
        switch action {
        case .volume:
            if muted {
                Image(systemName: "speaker.slash.fill")
            } else {
                Image(systemName: "speaker.wave.3.fill", variableValue: level ?? 0)
            }
        case .brightness:
            Image(systemName: (level ?? 0) > 0.5 ? "sun.max.fill" : "sun.min.fill")
                .contentTransition(.symbolEffect(.replace))
        case .off:
            Image(systemName: "nosign")
        }
    }

    private func capsule(tint: Color) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                Capsule().fill(.clear).kenarGlass(.regular.tint(tint.opacity(0.12)), in: Capsule())
                Rectangle()
                    .fill(LinearGradient(colors: [tint.opacity(0.95), tint.opacity(0.6)], startPoint: .top, endPoint: .bottom))
                    .frame(width: proxy.size.width - 8, height: max(0, proxy.size.height - 8) * min(max(level ?? 0, 0), 1))
                    .clipShape(Capsule())
                    .padding(.bottom, 4)
                    .animation(Motion.live, value: level)
            }
        }
        .frame(width: 44)
        .frame(maxHeight: .infinity)
    }

    private var numeral: some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text(level.map { "\(Int(($0 * 100).rounded()))" } ?? "–")
                .font(Typo.numeral(34))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText(value: level ?? 0))
                .animation(Motion.live, value: level)
            if level != nil {
                Text("%").font(Typo.numeral(13)).foregroundStyle(.secondary)
            }
        }
        .frame(height: 40)
    }
}

// MARK: - Hero card (Home)

/// The Home hero: the live trackpad flanked by one gauge per edge, mirroring the physical layout.
struct HeroCard: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var surface: Surface { model.status.surface ?? .macBookPro14 }
    private var settings: KenarCore.Settings { model.settings }

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 16) {
                gauge(for: settings.edges.left)
                Group {
                    if model.status.running {
                        TrackpadSlab(
                            engine: model.engine, surface: surface, band: settings.thresholds.band,
                            left: settings.edges.left, right: settings.edges.right,
                            leftLevel: level(settings.edges.left), rightLevel: level(settings.edges.right),
                            engaged: engagedEdge, zones: model.zoneEdit(surface: surface), dimmed: !settings.enabled)
                    } else {
                        EmptyTrackpad(surface: surface)
                    }
                }
                .frame(width: 400)
                gauge(for: settings.edges.right)
            }
            Text(caption)
                .font(Typo.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(
            reduceTransparency ? AnyShapeStyle(Color(nsColor: .controlBackgroundColor)) : AnyShapeStyle(.primary.opacity(0.05)),
            in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(.primary.opacity(0.10), lineWidth: 0.5))
        .overlay(alignment: .bottomTrailing) {
            if !settings.enabled {
                Text("Paused").font(Typo.caption.weight(.medium)).foregroundStyle(.secondary).padding(.trailing, 20).padding(.bottom, 14)
            }
        }
    }

    private var caption: String {
        guard model.status.running, let name = model.status.trackpad else { return "No trackpad connected" }
        return "\(name) · \(Int(surface.widthMillimetres.rounded())) × \(Int(surface.heightMillimetres.rounded())) mm"
    }

    private var engagedEdge: KenarCore.Edge? {
        guard let action = model.live.engaged else { return nil }
        if settings.edges.left == action { return .left }
        if settings.edges.right == action { return .right }
        return nil
    }

    private func level(_ action: EdgeAction) -> Double? {
        switch action {
        case .volume: model.live.volume
        case .brightness: model.live.brightness
        case .off: nil
        }
    }

    private func gauge(for action: EdgeAction) -> some View {
        EdgeGauge(
            action: action, level: level(action), muted: action == .volume && model.live.volumeMuted,
            caption: captionText(action), engaged: model.live.engaged == action && action != .off,
            enabled: settings.enabled && action != .off)
            .frame(height: 246)
            .opacity(action == .off ? 0.5 : 1)
    }

    private func captionText(_ action: EdgeAction) -> String {
        switch action {
        case .volume: model.live.volume == nil ? "Fixed volume" : model.live.volumeName
        case .brightness: model.live.brightness == nil ? "Display off" : "Built-in display"
        case .off: "Edge off"
        }
    }
}

/// The trackpad slot when no trackpad could be opened: a dashed outline. The banner above carries the reason and
/// the Restart button.
struct EmptyTrackpad: View {
    let surface: Surface

    var body: some View {
        GeometryReader { proxy in
            let radius = proxy.size.width * 0.045
            VStack(spacing: 10) {
                Image(systemName: "hand.point.up.left").font(.system(size: 28, weight: .light)).foregroundStyle(.secondary)
                Text("No trackpad found").font(Typo.rowStrong)
                Text("Edge slides need a trackpad. Kenar looks again when you restart the connection.")
                    .font(Typo.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        }
        .aspectRatio(surface.widthMillimetres / surface.heightMillimetres, contentMode: .fit)
    }
}

extension AppModel {
    /// The zones the trackpad drawing lets the user drag: the top seek strip while seeking is on, the bottom flick
    /// zone while flicks are on.
    func zoneEdit(surface: Surface) -> ZoneEdit {
        ZoneEdit(
            top: settings.swipe.seek
                ? Binding(get: { self.settings.thresholds.topBand }, set: { self.settings.thresholds.topBand = $0 })
                : nil,
            bottom: settings.swipe.enabled
                ? Binding(get: { self.settings.swipe.flickZone }, set: { self.settings.swipe.flickZone = $0 }) : nil,
            topRange: GestureThresholds.minimumTopBand...GestureThresholds.maximumTopBand,
            bottomRange: SwipeSettings.flickZoneRange, heightMillimetres: surface.heightMillimetres)
    }
}
