import EdgewiseCore
import SwiftUI

/// How everything in the window moves: one spring for each kind of change, set by its response (about the seconds it
/// takes to arrive) and its damping (1 arrives without overshooting; less overshoots a little). Springs keep their
/// speed when a change is interrupted, so a zone clicked again mid-way turns around instead of restarting. Controls
/// never bounce; only the attempt chip, which is feedback and not a control, overshoots, by about 4 %. With Reduce
/// Motion every spring becomes the same short crossfade and nothing travels. `docs/DESIGN.md` has the table.
///
/// The live fingers are not here in springs: they move on the display link, at the display's rate, in plain seconds
/// below.
enum Motion {
    struct Curve: Sendable {
        let response: Double
        let damping: Double

        var spring: SwiftUI.Spring { SwiftUI.Spring(response: response, dampingRatio: damping) }
        var animation: Animation { .spring(spring) }

        /// The animation to use: the spring, or with Reduce Motion the crossfade.
        func animation(reduceMotion: Bool) -> Animation { reduceMotion ? Motion.crossfade : animation }

        /// How far the change has come `time` seconds after it began: 0 at the start, 1 at rest (a little past 1 on an
        /// overshoot). The filmstrips draw their frames from this, the same curve the animation runs.
        func progress(at time: Double) -> Double {
            time <= 0 ? 0 : spring.value(target: 1.0, time: time)
        }

        /// When the change has arrived for the eye: from then on it stays within 1 % of rest, seconds.
        var arrivalTime: Double {
            var arrived = 0.0
            for step in stride(from: 3.0, through: 0, by: -0.005) where abs(1 - progress(at: step)) > 0.01 {
                arrived = step + 0.005
                break
            }
            return arrived
        }
    }

    /// The pointer moving onto a zone, a tile or a row: light comes up as fast as the eye follows.
    static let hover = Curve(response: 0.18, damping: 1)
    /// A zone becoming the selected one: its light and its grips arrive, the last zone's leave.
    static let select = Curve(response: 0.3, damping: 0.9)
    /// A panel arriving or leaving beside the trackpad (the inspector, the health banner), with the trackpad making
    /// room in the same motion.
    static let panel = Curve(response: 0.44, damping: 0.88)
    /// Content replaced in place: the inspector moving to another zone, the calibration instruction, a new song.
    static let swap = Curve(response: 0.32, damping: 1)
    /// A level deeper inside the inspector (the action grid) and back.
    static let push = Curve(response: 0.36, damping: 0.92)
    /// Gestures, Calibrate and Settings, and calibration's phases.
    static let mode = Curve(response: 0.42, damping: 1)
    /// Calibration's target moving to the next zone it asks for.
    static let target = Curve(response: 0.5, damping: 0.86)
    /// Numbers and bars following a value: levels, counters, the step track, size readouts.
    static let level = Curve(response: 0.24, damping: 1)
    /// An attempt's chip landing in calibration.
    static let pop = Curve(response: 0.3, damping: 0.72)
    /// The result's rows arriving one after another.
    static let reveal = Curve(response: 0.46, damping: 0.95)
    /// The gap between two rows of the result arriving, seconds.
    static let revealStagger = 0.04

    // The HUD island's changes, run by its display link (`MotionTrack`). It appears and goes where it stands, through a
    // blur, never travelling; contents trade places through a blur while the glass morphs with a hair of overshoot;
    // only the placement outline travels far. The owner found the first calm cut "tak tak" (things snapping on and
    // off) and a rise from below wrong: "it should just appear, with a blur".
    /// The island coming up: it grows from 97 % as the glass fades in and the content comes out of an 18 pt blur
    /// (about 600 ms, slow on purpose: the owner found 420 ms too quick to read as a blur).
    static let islandIn = Curve(response: 0.58, damping: 0.88)
    /// The island's glass fading in or out (about 450 ms).
    static let islandFade = Curve(response: 0.42, damping: 1)
    /// The island changing from one content to another: its width, height and corners, with 0.8 % overshoot (about
    /// 320 ms); the old content blurs and fades as the new one comes into focus on the same curve. Slower than it was
    /// (0.36 s) so a change of content reads as one thing becoming another: the owner asked for a transition between
    /// them.
    static let islandMorph = Curve(response: 0.46, damping: 0.84)
    /// The island going: it fades and shrinks to 97.5 % as the content blurs away (about 380 ms).
    static let islandOut = Curve(response: 0.36, damping: 1)
    /// A level's bar and number following the finger: each new level glides there instead of jumping a step (about
    /// 200 ms, critically damped, so it never passes the level).
    static let levelFollow = Curve(response: 0.15, damping: 1)
    /// A value gliding where it goes: the progress line after a skip, the strip's highlight, the boost re-scaling the
    /// bar, a pull let go, a label or play state replaced in place (about 260 ms).
    static let glide = Curve(response: 0.28, damping: 0.95)
    /// The window placement outline moving between targets on the screen, and the lit window in the little screen;
    /// the one thing allowed to travel far. A spring with 1.5 % overshoot (about 450 ms), like the window's own glide:
    /// the owner wanted it longer and springy, "not pat pat, but don't overdo it".
    static let outline = Curve(response: 0.45, damping: 0.8)
    /// A count's pulse: kicked by `bumpKick` and critically damped, so it grows to 6 % and settles back without
    /// going under.
    static let bump = Curve(response: 0.34, damping: 1)
    /// The speed that gives `bump` a 6 % peak: 6 % × ω × e, with ω = 2π / response.
    static let bumpKick = 0.06 * (2 * Double.pi / bump.response) * exp(1.0)

    /// Every spring's stand-in under Reduce Motion: a short fade, nothing moving.
    static let crossfade = Animation.easeInOut(duration: 0.16)
    /// The same fade in seconds, for motion the HUD runs itself.
    static let crossfadeSeconds = 0.16

    // The live drawing, run by the display link at the display's rate (120 Hz on ProMotion), in seconds.
    /// A finger's light coming up as it lands.
    static let fingerAppear: Double = 0.1
    /// A finger's light going out after it lifts.
    static let fingerFade: Double = 0.28
    /// How much of a finger's path its trail keeps.
    static let fingerTrail: Double = 0.14
    /// A zone's light rising under a finger, and falling after it leaves.
    static let zoneRise: Double = 0.06
    static let zoneFade: Double = 0.35
    /// Half a breath of calibration's target, seconds.
    static let breath: Double = 0.85
}

// MARK: - Filmstrips

/// One moment inside one of the window's motions, for the filmstrips `--snapshot-ui` draws: a snapshot cannot show
/// motion, so it shows frames of it. The views taking part in `scene` draw themselves as they are `time` seconds after
/// the change, each from its own curve in `Motion`, instead of animating: the same modifiers and curves the window
/// animates with.
struct MotionFrame {
    enum Scene {
        /// No zone was selected; the one now selected opens the inspector.
        case inspectorOpens
        /// The inspector showed `from`; the selection moved to the zone now selected.
        case zoneChanges(from: PadZone)
        /// The window showed `from`; it now shows the current mode.
        case modeChanges(from: WindowMode)
        /// Calibration showed `from`; an attempt landed and it moved on to the current progress.
        case calibrationAdvances(from: CalibrationProgress)
    }

    let scene: Scene
    let time: Double

    func progress(_ curve: Motion.Curve) -> Double { curve.progress(at: time) }
}

extension EnvironmentValues {
    /// Set only while a filmstrip frame is drawn.
    @Entry var motionFrame: MotionFrame? = nil
}

// MARK: - Shared movements

/// Content replaced in place. What leaves fades within the first half of the change and drifts a little upwards; what
/// arrives waits a moment, then rises into place as it fades in, so the two are never half-visible on top of each
/// other.
struct SwapEffect: ViewModifier, Animatable {
    enum Role { case arriving, leaving }

    let role: Role
    /// 0: in place and shown; 1: gone.
    var away: Double
    /// How far it drifts, points; 0 under Reduce Motion.
    let distance: CGFloat

    nonisolated var animatableData: Double {
        get { away }
        set { away = newValue }
    }

    func body(content: Content) -> some View {
        switch role {
        case .leaving:
            content.opacity(max(0, 1 - away / 0.45)).offset(y: -distance * away * 0.6)
        case .arriving:
            content.opacity(min(1, max(0, (1 - away - 0.2) / 0.6))).offset(y: distance * away)
        }
    }
}

/// A panel beside the trackpad: it slides in from the window's edge as the trackpad makes room, fading in over the
/// first half of the way so it never reads as a hard slab.
struct PanelPresence: ViewModifier, Animatable {
    /// 0: away; 1: in place.
    var presence: Double
    /// How far it slides, points; 0 under Reduce Motion.
    let travel: CGFloat

    nonisolated var animatableData: Double {
        get { presence }
        set { presence = newValue }
    }

    func body(content: Content) -> some View {
        content
            .opacity(min(1, max(0, presence / 0.5)))
            .offset(x: (1 - presence) * travel)
    }
}

/// A whole scene arriving (a mode, a calibration phase): the old one is gone within the first third, the new one
/// settles up into place from a hair smaller.
struct SceneSettle: ViewModifier, Animatable {
    enum Role { case arriving, leaving }

    let role: Role
    var away: Double
    /// False under Reduce Motion: only the fade.
    let moves: Bool

    nonisolated var animatableData: Double {
        get { away }
        set { away = newValue }
    }

    func body(content: Content) -> some View {
        switch role {
        case .leaving:
            content.opacity(max(0, 1 - away / 0.35))
        case .arriving:
            content
                .opacity(min(1, max(0, (1 - away - 0.1) / 0.55)))
                .scaleEffect(moves ? 1 - 0.012 * away : 1)
                .offset(y: moves ? 12 * away : 0)
        }
    }
}

/// Something small landing: it grows from a third of its size as it fades in.
struct PopEffect: ViewModifier, Animatable {
    /// 0: not there yet; 1: landed.
    var landed: Double
    let moves: Bool
    /// Where it grows from, in the view's unit square: its own place when the view fills a larger frame.
    var anchor: UnitPoint = .center

    nonisolated var animatableData: Double {
        get { landed }
        set { landed = newValue }
    }

    func body(content: Content) -> some View {
        content
            .opacity(min(1, max(0, landed / 0.4)))
            .scaleEffect(moves ? 0.3 + 0.7 * landed : 1, anchor: anchor)
    }
}

extension AnyTransition {
    /// Content replaced in place (`SwapEffect`).
    static func swap(distance: CGFloat = 8, reduceMotion: Bool) -> AnyTransition {
        let distance = reduceMotion ? 0 : distance
        return .asymmetric(
            insertion: .modifier(
                active: SwapEffect(role: .arriving, away: 1, distance: distance),
                identity: SwapEffect(role: .arriving, away: 0, distance: distance)),
            removal: .modifier(
                active: SwapEffect(role: .leaving, away: 1, distance: distance),
                identity: SwapEffect(role: .leaving, away: 0, distance: distance)))
    }

    /// A whole scene arriving (`SceneSettle`).
    static func settle(reduceMotion: Bool) -> AnyTransition {
        .asymmetric(
            insertion: .modifier(
                active: SceneSettle(role: .arriving, away: 1, moves: !reduceMotion),
                identity: SceneSettle(role: .arriving, away: 0, moves: !reduceMotion)),
            removal: .modifier(
                active: SceneSettle(role: .leaving, away: 1, moves: !reduceMotion),
                identity: SceneSettle(role: .leaving, away: 0, moves: !reduceMotion)))
    }

    /// Something small landing (`PopEffect`), growing from `anchor`; it leaves with a plain fade.
    static func pop(reduceMotion: Bool, anchor: UnitPoint = .center) -> AnyTransition {
        .asymmetric(
            insertion: .modifier(
                active: PopEffect(landed: 0, moves: !reduceMotion, anchor: anchor),
                identity: PopEffect(landed: 1, moves: !reduceMotion, anchor: anchor)),
            removal: .opacity)
    }

    /// A level of the inspector sliding in from one side and out to the same side.
    static func push(from edge: HorizontalEdge, reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        let offset: CGFloat = edge == .trailing ? 28 : -28
        return .modifier(active: PushEffect(shift: offset, shown: 0), identity: PushEffect(shift: offset, shown: 1))
    }
}

/// One level of the inspector sliding sideways: in from `shift` points away as it fades in, out the same way.
struct PushEffect: ViewModifier, Animatable {
    let shift: CGFloat
    var shown: Double

    nonisolated var animatableData: Double {
        get { shown }
        set { shown = newValue }
    }

    func body(content: Content) -> some View {
        content
            .opacity(min(1, max(0, (shown - 0.15) / 0.6)))
            .offset(x: shift * (1 - shown))
    }
}

extension ContentTransition {
    /// Digits that roll to a new value; under Reduce Motion they simply fade.
    static func digits(_ value: Double, reduceMotion: Bool) -> ContentTransition {
        reduceMotion ? .opacity : .numericText(value: value)
    }

    /// Digits that roll, downward when counting down; under Reduce Motion they simply fade.
    static func digits(countsDown: Bool = false, reduceMotion: Bool) -> ContentTransition {
        reduceMotion ? .opacity : .numericText(countsDown: countsDown)
    }
}
