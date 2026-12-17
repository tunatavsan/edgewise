import EdgewiseCore
import SwiftUI

/// The trackpad during a calibration step. The zone the attempt asks for stands out and the others step back; in a
/// step of ordinary use every zone steps back, so the plain middle reads as the place to work. Until the step's first
/// try a ghost finger plays the gesture. The live fingers draw on top at the display's rate.
struct CalibrationPad: View {
    let settings: EdgewiseSettings
    let surface: Surface
    let live: LiveTouches
    /// The zone the current attempt asks for; nil in a step of ordinary use.
    let focus: PadZone?
    /// The gesture to play until the step's first try.
    let ghost: CalibrationTarget?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Drawn as working even while Edgewise is paused: calibration reads the trackpad either way.
        let drawn = { var settings = settings; settings.enabled = true; return settings }()
        GeometryReader { proxy in
            let size = proxy.size
            let layout = PadLayout(settings: drawn, surface: surface)
            let radius = min(size.width, size.height) * 0.07
            ZStack(alignment: .topLeading) {
                TrackpadDrawing(settings: drawn, surface: surface, style: .live, selection: focus)
                ForEach(PadZone.all) { zone in
                    scrim(zone, layout: layout, size: size, radius: radius)
                }
                if let focus, let cell = layout.rects[focus] {
                    let frame = TrackpadDrawing.tileFrame(cell, in: size)
                    FocusPulse(
                        radii: TrackpadDrawing.radii(for: cell, frame: frame, padRadius: radius),
                        tint: ZoneLook.make(focus, settings: drawn).category.tint
                    )
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .id(focus)
                    .transition(.opacity)
                }
                if let ghost {
                    GhostFinger(
                        target: ghost, layout: layout,
                        tint: ZoneLook.make(CalibrationWords.zone(ghost), settings: drawn).category.tint
                    )
                    .frame(width: size.width, height: size.height)
                    .transition(.opacity)
                }
                LiveFingers(live: live, layout: layout, categories: ZoneLook.categories(drawn))
                    .frame(width: size.width, height: size.height)
            }
            .frame(width: size.width, height: size.height)
        }
        .aspectRatio(surface.widthMillimetres / surface.heightMillimetres, contentMode: .fit)
        .allowsHitTesting(false)
        .animation(Motion.adaptive(Motion.select, reduceMotion: reduceMotion), value: focus)
        .animation(Motion.adaptive(Motion.quick, reduceMotion: reduceMotion), value: ghost)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(focus.map { "Trackpad. Target: \($0.title)" } ?? "Trackpad")
    }

    /// Bare pad laid over a tile that steps back: the pad's own gradient, lined up with the pad, so the tile seems to
    /// sink into it.
    private func scrim(_ zone: PadZone, layout: PadLayout, size: CGSize, radius: CGFloat) -> some View {
        let cell = layout.rects[zone] ?? .zero
        let frame = TrackpadDrawing.tileFrame(cell, in: size)
        let shape = UnevenRoundedRectangle(
            cornerRadii: TrackpadDrawing.radii(for: cell, frame: frame, padRadius: radius), style: .continuous)
        let height = max(frame.height, 1)
        let gradient = LinearGradient(
            colors: [Palette.padTop, Palette.padBottom], startPoint: UnitPoint(x: 0.5, y: -frame.minY / height),
            endPoint: UnitPoint(x: 0.5, y: (size.height - frame.minY) / height))
        let dim = zone == focus ? 0 : (focus == nil ? 0.5 : 0.72)
        return shape.fill(gradient)
            .opacity(frame.width < 4 || frame.height < 4 ? 0 : dim)
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
    }
}

extension CalibrationPad: Equatable {
    nonisolated static func == (a: CalibrationPad, b: CalibrationPad) -> Bool {
        a.settings == b.settings && a.surface == b.surface && a.live === b.live && a.focus == b.focus
            && a.ghost == b.ghost
    }
}

/// A ring that keeps leaving the target tile, like a ripple: "here".
private struct FocusPulse: View {
    let radii: RectangleCornerRadii
    let tint: Color
    @State private var spreading = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        let still = reduceMotion || isSnapshot
        let grown = RectangleCornerRadii(
            topLeading: radii.topLeading + 4, bottomLeading: radii.bottomLeading + 4,
            bottomTrailing: radii.bottomTrailing + 4, topTrailing: radii.topTrailing + 4)
        UnevenRoundedRectangle(cornerRadii: grown, style: .continuous)
            .strokeBorder(tint, lineWidth: 2)
            .padding(-4)
            .scaleEffect(spreading ? 1.06 : 1)
            .opacity(still ? 0.4 : (spreading ? 0 : 0.7))
            .onAppear {
                guard !still else { return }
                withAnimation(.easeOut(duration: 1.3).repeatForever(autoreverses: false)) { spreading = true }
            }
    }
}

// MARK: - Ghost finger

/// A see-through finger that plays the gesture an attempt asks for, at the display's rate. Offscreen and with Reduce
/// Motion it holds one telling pose instead.
private struct GhostFinger: View {
    let target: CalibrationTarget
    let layout: PadLayout
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        let still = reduceMotion || isSnapshot
        TimelineView(.animation(minimumInterval: nil, paused: still)) { context in
            Canvas { canvas, size in
                let motion = GhostMotion(target: target, layout: layout)
                let time = still ? motion.tellingMoment : context.date.timeIntervalSinceReferenceDate
                draw(motion.pose(at: time), motion: motion, time: time, in: &canvas, size: size)
            }
        }
    }

    private func draw(_ pose: GhostMotion.Pose, motion: GhostMotion, time: Double, in canvas: inout GraphicsContext,
                      size: CGSize)
    {
        let millimetre = size.width / layout.surface.widthMillimetres
        let diameter = 9 * millimetre
        func point(_ normalised: CGPoint) -> CGPoint { PadLayout.viewPoint(normalised, in: size) }
        if let ring = pose.ring {
            let radius = ring.radius * millimetre
            let centre = point(pose.point)
            canvas.stroke(
                Path(ellipseIn: CGRect(origin: centre, size: .zero).insetBy(dx: -radius, dy: -radius)),
                with: .color(tint.opacity(ring.alpha)), lineWidth: 1.5)
        }
        guard pose.alpha > 0.01 else { return }
        // The trail: where the ghost was over the last tenth of a second.
        let trail = (1...6).map { motion.pose(at: time - Double($0) * 0.018) }.filter { $0.alpha > 0.01 }
        if !trail.isEmpty {
            var path = Path()
            path.move(to: point(pose.point))
            for earlier in trail { path.addLine(to: point(earlier.point)) }
            canvas.stroke(
                path, with: .color(tint.opacity(0.2 * pose.alpha)),
                style: StrokeStyle(lineWidth: diameter * 0.55, lineCap: .round, lineJoin: .round))
        }
        let disc = diameter * pose.scale
        let centre = point(pose.point)
        let rect = CGRect(x: centre.x - disc / 2, y: centre.y - disc / 2, width: disc, height: disc)
        let halo = rect.insetBy(dx: -disc * 0.35, dy: -disc * 0.35)
        canvas.fill(Path(ellipseIn: halo), with: .color(tint.opacity(0.1 * pose.alpha)))
        canvas.fill(Path(ellipseIn: rect), with: .color(tint.opacity(0.3 * pose.alpha)))
        canvas.stroke(Path(ellipseIn: rect), with: .color(tint.opacity(0.9 * pose.alpha)), lineWidth: 1.5)
    }
}

/// Where the ghost is at a moment: each gesture is a short loop over its zone.
struct GhostMotion {
    struct Pose {
        /// Normalised pad position (y up).
        var point: CGPoint
        var alpha: Double
        var scale: Double = 1
        /// A ring spreading from the point (a tap landing, the top edge's tick): radius in millimetres.
        var ring: (radius: Double, alpha: Double)?
    }

    let target: CalibrationTarget
    let layout: PadLayout

    var period: Double {
        switch target {
        case .edgeSlide: 2.6
        case .bottomTap: 1.6
        case .bottomFlick: 1.8
        case .topScrub: 3.0
        case .cornerDoubleTap: 1.9
        }
    }

    /// A moment in the loop that shows the gesture best in a still picture.
    var tellingMoment: Double {
        switch target {
        case .edgeSlide: 0.95
        case .bottomTap: 0.2
        case .bottomFlick: 0.33
        case .topScrub: 1.35
        case .cornerDoubleTap: 0.4
        }
    }

    func pose(at time: Double) -> Pose {
        let u = time.truncatingRemainder(dividingBy: period) + (time < 0 ? period : 0)
        switch target {
        case .edgeSlide(let edge):
            let rect = layout.rects[.edge(edge)] ?? .zero
            let low = rect.minY + rect.height * 0.22, high = rect.minY + rect.height * 0.78
            let y: Double
            if u < 0.25 {
                y = low
            } else if u < 1.15 {
                y = low + (high - low) * smooth((u - 0.25) / 0.9)
            } else if u < 2.05 {
                y = high - (high - low) * smooth((u - 1.15) / 0.9)
            } else {
                y = low
            }
            return Pose(point: CGPoint(x: rect.midX, y: y), alpha: fade(u, in: 0, 0.25, out: 2.05, 2.3))
        case .bottomTap(let zone):
            let rect = layout.rects[.bottom(zone)] ?? .zero
            return tap(at: CGPoint(x: rect.midX, y: rect.midY), u: u, start: 0)
        case .bottomFlick(let direction):
            let rect = layout.rects[.flick] ?? .zero
            let sign: Double = direction == .right ? 1 : -1
            let from = 0.5 - 0.1 * sign, to = 0.5 + 0.13 * sign
            let progress = u < 0.15 ? 0 : min(1, (u - 0.15) / 0.25)
            // A flick speeds up as it goes.
            let x = from + (to - from) * progress * progress
            return Pose(point: CGPoint(x: x, y: rect.midY), alpha: fade(u, in: 0, 0.15, out: 0.4, 0.6))
        case .topScrub:
            let rect = layout.rects[.top] ?? .zero
            let from = 0.42, to = 0.62
            let x = u < 0.8 ? from : from + (to - from) * smooth(min(1, (u - 0.8) / 1.0))
            var pose = Pose(point: CGPoint(x: x, y: rect.midY), alpha: fade(u, in: 0, 0.2, out: 1.8, 2.1))
            if u >= 0.7, u < 1.3 {
                let spread = (u - 0.7) / 0.6
                pose.ring = (radius: 5 + 7 * spread, alpha: 0.6 * (1 - spread))
            }
            return pose
        case .cornerDoubleTap(let corner):
            let rect = layout.rects[.corner(corner)] ?? .zero
            let centre = CGPoint(x: rect.midX, y: rect.midY)
            return u < 0.3 ? tap(at: centre, u: u, start: 0) : tap(at: centre, u: u, start: 0.3)
        }
    }

    /// A finger landing at `point` at `start`, lifting soon after, with a ring spreading from where it landed.
    private func tap(at point: CGPoint, u: Double, start: Double) -> Pose {
        let local = u - start
        var pose = Pose(
            point: point, alpha: fade(local, in: 0, 0.08, out: 0.16, 0.3),
            scale: 0.8 + 0.2 * smooth(min(1, max(0, local) / 0.08)))
        if local >= 0.08, local < 0.6 {
            let spread = (local - 0.08) / 0.52
            pose.ring = (radius: 5 + 8 * spread, alpha: 0.7 * (1 - spread))
        }
        return pose
    }

    /// 0 before `inStart`, rising to 1 by `inEnd`, falling back to 0 between `outStart` and `outEnd`.
    private func fade(_ u: Double, in inStart: Double, _ inEnd: Double, out outStart: Double, _ outEnd: Double)
        -> Double
    {
        if u < inStart || u >= outEnd { return 0 }
        if u < inEnd { return smooth((u - inStart) / (inEnd - inStart)) }
        if u < outStart { return 1 }
        return 1 - smooth((u - outStart) / (outEnd - outStart))
    }

    private func smooth(_ t: Double) -> Double {
        let t = min(max(t, 0), 1)
        return t * t * (3 - 2 * t)
    }
}
