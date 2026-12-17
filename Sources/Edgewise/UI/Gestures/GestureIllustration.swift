import EdgewiseCore
import SwiftUI

/// A small picture of the gesture: a finger on a miniature trackpad doing what the zone answers (sliding along the
/// edge, tapping, flicking, resting then sliding, double-tapping). It plays a few loops when the zone is chosen and
/// again while the pointer is over it, then rests on its still pose: a loop left running redrew the window sixty
/// times a second for as long as it stayed open. Still, with an arrow, under Reduce Motion and in snapshots.
struct GestureIllustration: View {
    let zone: PadZone
    let settings: EdgewiseSettings
    let surface: Surface
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var playing = true
    @State private var hovering = false

    /// Loops played each time the zone is chosen or the pointer comes over the picture.
    static let loops = 3.0

    /// Seconds per loop.
    private var period: Double {
        switch zone {
        case .edge: 2.4
        case .top: 2.6
        default: 1.8
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height - 24
            let width = height * CGFloat(surface.widthMillimetres / surface.heightMillimetres)
            ZStack {
                PadSlab(settings: settings, surface: surface)
                    .frame(width: width, height: height)
                ZoneGlow(
                    zone: zone, layout: PadLayout(settings: settings, surface: surface), tint: tint,
                    level: ZoneLevel(select: 1)
                )
                .frame(width: width, height: height)
                if isSnapshot || reduceMotion || !playing {
                    finger(at: Self.stillTime(zone), size: CGSize(width: width, height: height), still: true)
                        .transition(.opacity)
                } else {
                    TimelineView(.animation(minimumInterval: 1 / 60)) { timeline in
                        let t = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
                        finger(at: t, size: CGSize(width: width, height: height), still: false)
                    }
                    .transition(.opacity)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .animation(Motion.swap.animation(reduceMotion: reduceMotion), value: playing)
        }
        .onHover { hovering = $0 }
        // Plays when the zone is chosen and whenever the pointer comes over it; the task restarts on either change.
        .task(id: PlayKey(zone: zone, hovering: hovering)) {
            guard !isSnapshot, !reduceMotion else { return }
            playing = true
            if hovering { return }
            try? await Task.sleep(for: .seconds(period * Self.loops))
            if !Task.isCancelled { playing = false }
        }
        .accessibilityElement()
        .accessibilityLabel(zone.gesture)
    }

    private var tint: Color { ZoneLook.make(zone, settings: settings).category.tint }

    /// The finger at loop time `t` (0...1), drawn over a slab of `size`.
    private func finger(at t: Double, size: CGSize, still: Bool) -> some View {
        let layout = PadLayout(settings: settings, surface: surface)
        let geometry = PadGeometry(size: size, surface: surface)
        let rect = geometry.rect(layout.reach(of: zone) ?? .zero)
        let motion = Self.motion(zone, t: t, rect: rect)
        let dot = max(8, geometry.millimetre * 9)
        let ink = colorScheme == .dark ? Color.white : Color(white: 0.15)
        return Canvas { context, _ in
            // The trail.
            if motion.trail.count > 1 {
                var path = Path()
                path.addLines(motion.trail)
                context.stroke(
                    path, with: .color(ink.opacity(0.22 * motion.opacity)),
                    style: StrokeStyle(lineWidth: dot * 0.45, lineCap: .round, lineJoin: .round))
            }
            // A ripple where a tap lands.
            for ripple in motion.ripples {
                let radius = dot * (0.6 + 1.6 * ripple)
                context.stroke(
                    Path(ellipseIn: CGRect(x: motion.point.x - radius, y: motion.point.y - radius, width: radius * 2, height: radius * 2)),
                    with: .color(tint.opacity(0.8 * (1 - ripple))), lineWidth: 1.5)
            }
            // The rest ring of the top edge, filling while the finger waits for the tick.
            if let charge = motion.charge {
                let radius = dot * 0.95
                var arc = Path()
                arc.addArc(
                    center: motion.point, radius: radius, startAngle: .degrees(-90),
                    endAngle: .degrees(-90 + 360 * charge), clockwise: false)
                context.stroke(arc, with: .color(tint), lineWidth: 1.5)
            }
            let disc = dot * motion.press
            context.fill(
                Path(ellipseIn: CGRect(x: motion.point.x - disc / 2, y: motion.point.y - disc / 2, width: disc, height: disc)),
                with: .color(ink.opacity(0.9 * motion.opacity)))
            if still, let arrow = Self.arrow(zone) {
                var resolved = context.resolve(Image(systemName: arrow))
                resolved.shading = .color(tint)
                let side: CGFloat = 12
                let at = Self.arrowPoint(zone, rect: rect, dot: dot)
                context.draw(resolved, in: CGRect(x: at.x - side / 2, y: at.y - side / 2, width: side, height: side))
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    private struct Pose {
        var point: CGPoint
        var trail: [CGPoint] = []
        var opacity: Double = 1
        var press: Double = 1
        var ripples: [Double] = []
        var charge: Double?
    }

    private static func motion(_ zone: PadZone, t: Double, rect: CGRect) -> Pose {
        func ease(_ x: Double) -> Double { x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2 }
        func fade(_ t: Double, in start: Double, _ end: Double) -> Double {
            min(1, max(0, min((t - start) / 0.06, (end - t) / 0.08)))
        }
        switch zone {
        case .edge:
            // Up and down the band, with a trail.
            let phase = ease(t < 0.5 ? t * 2 : 2 - t * 2)
            let y = rect.maxY - rect.height * (0.2 + 0.6 * phase)
            let x = rect.midX
            let previous = ease(t < 0.5 ? max(0, t - 0.05) * 2 : 2 - min(1, t + 0.05) * 2)
            let trailY = rect.maxY - rect.height * (0.2 + 0.6 * previous)
            return Pose(point: CGPoint(x: x, y: y), trail: [CGPoint(x: x, y: trailY), CGPoint(x: x, y: y)])
        case .bottom:
            let local = t
            let down = local > 0.18 && local < 0.4
            let ripple = local > 0.3 && local < 0.75 ? (local - 0.3) / 0.45 : nil
            return Pose(
                point: CGPoint(x: rect.midX, y: rect.midY), opacity: down ? 1 : (local >= 0.4 ? 0 : 0.0),
                press: down ? 0.85 : 1, ripples: ripple.map { [$0] } ?? [])
        case .corner:
            let first = t > 0.15 && t < 0.27
            let second = t > 0.36 && t < 0.48
            var ripples: [Double] = []
            if t > 0.2, t < 0.6 { ripples.append((t - 0.2) / 0.4) }
            if t > 0.41, t < 0.81 { ripples.append((t - 0.41) / 0.4) }
            return Pose(
                point: CGPoint(x: rect.midX, y: rect.midY), opacity: first || second ? 1 : 0, press: 0.85,
                ripples: ripples)
        case .flick:
            // Inside the strip the taps use, right, then left.
            let right = t < 0.5
            let local = right ? t * 2 : (t - 0.5) * 2
            let travel = ease(min(1, max(0, (local - 0.15) / 0.4)))
            let from = right ? 0.32 : 0.68, to = right ? 0.68 : 0.32
            let x = rect.minX + rect.width * (from + (to - from) * travel)
            let trailX = rect.minX + rect.width * (from + (to - from) * max(0, travel - 0.35))
            let y = rect.midY
            return Pose(
                point: CGPoint(x: x, y: y), trail: [CGPoint(x: trailX, y: y), CGPoint(x: x, y: y)],
                opacity: fade(local, in: 0.1, 0.62))
        case .top:
            // Rest (the ring fills), then slide sideways in steps.
            let rest = min(1, max(0, (t - 0.1) / 0.25))
            let slide = ease(min(1, max(0, (t - 0.4) / 0.35)))
            let x = rect.minX + rect.width * (0.3 + 0.4 * slide)
            let y = rect.midY
            return Pose(
                point: CGPoint(x: x, y: y),
                trail: slide > 0 ? [CGPoint(x: rect.minX + rect.width * 0.3, y: y), CGPoint(x: x, y: y)] : [],
                opacity: fade(t, in: 0.05, 0.85), charge: t < 0.4 ? rest : nil)
        }
    }

    /// The moment of the loop that says the most in a still picture.
    private static func stillTime(_ zone: PadZone) -> Double {
        switch zone {
        case .edge: 0.3
        case .bottom: 0.33
        case .corner: 0.44
        case .flick: 0.2
        case .top: 0.62
        }
    }

    private static func arrow(_ zone: PadZone) -> String? {
        if case .edge = zone { return "arrow.up.and.down" }
        return nil
    }

    private static func arrowPoint(_ zone: PadZone, rect: CGRect, dot: CGFloat) -> CGPoint {
        switch zone {
        case .edge(.left): CGPoint(x: rect.maxX + dot, y: rect.midY)
        case .edge(.right): CGPoint(x: rect.minX - dot, y: rect.midY)
        default: CGPoint(x: rect.midX, y: rect.midY)
        }
    }
}

/// What restarts the illustration's play.
private struct PlayKey: Equatable {
    let zone: PadZone
    let hovering: Bool
}
