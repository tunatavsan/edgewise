import AppKit
import KenarCore
import ObjectiveC
import SwiftUI
import os

/// The level HUD: one small plate of black Liquid Glass with 12 pt corners holding a small glyph, one continuous
/// bar of light with its bloom, and the value as a whole number (volume out of 100, brightness in nits).
///
/// The plate and what it carries come out of a soft blur where they stand, at their own size, and dissolve back
/// into it the same way; nothing slides and nothing grows. A finger resting on an edge shows it at rest: a thin bar,
/// no glow. The slide lights it: the bar swells and blooms, the more the higher the level. Pushed past the top of
/// its range the plate strains: its right side stretches out, it thins, and the bar runs past the mark where the
/// range ends. Volume springs back from there. Brightness breaks through into the boost: the plate snaps open to
/// the right and keeps growing, glowing warmer, all the way to the panel's peak.
///
/// The plate is one island with the song card (`SongCard.swift`): when a song changes it grows up and out from its
/// bottom edge into the card, and back. The glass is the system's own, clear and tinted black from inside, so the
/// desktop bends at its edges as it does under the Dock; the dark that keeps the content readable lies only behind
/// the content, never over the rim.
enum HUDMetrics {
    /// The plate at its normal size.
    static let plate = CGSize(width: 296, height: 44)
    static let cornerRadius: CGFloat = 12

    // Layout, left to right: glyph, bar, value.
    static let leading: CGFloat = 14.5
    static let trailing: CGFloat = 15.5
    static let glyphBox: CGFloat = 20
    static let glyphGap: CGFloat = 11
    static let valueGap: CGFloat = 15.5
    /// Room for "100" and for "1600 nits"; fixed, so the bar never changes length while a number grows a digit.
    static let numberWidth: CGFloat = 33
    static let nitsWidth: CGFloat = 68
    /// Room for a short note ("Battery low") that stands in for the reading at the brightness wall.
    static let noteWidth: CGFloat = 76

    // The bar.
    static let restingBar: CGFloat = 2.75
    static let litBar: CGFloat = 4.5
    /// The bar thins by this share at a full pull.
    static let pullThinning = 0.28

    // The bloom: the lit line drawn again as light, each time thicker by `spread` on either side, blurred by
    // `blur` and at `strength`. Close, middle and wide; together they fall off like a glow, not like an edge.
    static let bloom: [(spread: CGFloat, blur: CGFloat, strength: Double)] = [
        (0.5, 2, 0.3), (2.5, 5.5, 0.5), (4.5, 12, 0.6),
    ]
    /// The bloom at the bottom of the range, as a share of the bloom at the top.
    static let bloomFloor = 0.45

    // The plate past the top of the range. Only its right side moves; the left stays where it is.
    /// How far a full pull stretches the plate, and how much it thins top and bottom doing so.
    static let pullTravel: CGFloat = 20
    static let pullSqueeze: CGFloat = 1.5
    /// The boost opens the plate by `boostOpen`, then by `boostGrow` more over the boost range.
    static let boostOpen: CGFloat = 24
    static let boostGrow: CGFloat = 82
    /// The most the plate ever extends, overshoot included.
    static let maxReach: CGFloat = 116
    /// The bar turns fully warm this far past the mark.
    static let warmSpan: CGFloat = 100

    /// The room the island can take up: the level plate at the bottom with room to stretch to the right, and the
    /// card above and around it, centred on the plate. The panel adds room for the bloom and the glass's shadow.
    static let levelInset = (CardMetrics.size.width - plate.width) / 2
    static let stage = CGSize(
        width: max(CardMetrics.size.width, levelInset + plate.width + maxReach),
        height: max(plate.height, CardMetrics.size.height))
    static let margin: CGFloat = 28
    static var panel: CGSize { CGSize(width: stage.width + margin * 2, height: stage.height + margin * 2) }
    /// The level plate's corner in the panel, top left origin.
    static var levelOrigin: CGPoint { CGPoint(x: margin + levelInset, y: margin + stage.height - plate.height) }
    /// The card in the panel: its bottom edge is the level plate's.
    static var cardBox: CGRect {
        CGRect(
            x: margin, y: margin + stage.height - CardMetrics.size.height, width: CardMetrics.size.width,
            height: CardMetrics.size.height)
    }

    // The black of the plate is the glass's own tint (`GlassRecipe`), so the desktop seen through the glass is
    // darkened inside it and still bends at the rim; nothing opaque lies over the glass. Where the content sits the
    // plate is darker again, by a soft scrim that fades out well inside the rim.
    /// The scrim's room inside the plate's outline, and how softly it fades.
    static let scrimInset = CGSize(width: 9, height: 11)
    static let scrimBlur: CGFloat = 7

    // The way in and out.
    /// The blur the plate and what it carries come out of and go into.
    static let entryBlur: CGFloat = 16
    /// The share of the way in by which it is sharp; what is left is opacity alone.
    static let entrySharp = 0.88
    /// The share of the way in at which the plate's own sharp edge starts to show through the soft shape it comes
    /// out of.
    static let entrySolid = 0.25
    /// The blur the level goes into and comes out of while the island turns into the card and back.
    static let morphBlur: CGFloat = 6
    /// How far into its way in a panel is first drawn: one frame at 120 Hz.
    static let firstFrame = 1.0 / 120

    // Timing.
    /// A touch that never became a slide leaves sooner than the setting says.
    static let peekLinger = 0.45
    /// A pull nobody holds (a key pressed at the wall) stays out this long, then springs back.
    static let nudgeHold = 0.14
    /// Gap above the Dock or another bar along the bottom edge, and the least distance from the screen's bottom.
    static let dockGap: CGFloat = 14
    static let bottomInset: CGFloat = 44
}

/// The springs. Every move is a spring that is re-aimed in flight, so nothing jumps when states arrive mid-move.
enum HUDSprings {
    /// The fill behind the level: critically damped and short. Volume moves in steps and gets a longer glide;
    /// brightness arrives continuously and only has the gaps between updates smoothed.
    static func follow(_ action: EdgeAction) -> Spring {
        action == .volume ? Spring(response: 0.22, dampingRatio: 1) : Spring(response: 0.13, dampingRatio: 1)
    }
    /// Rest to lit when the slide begins, and back.
    static let wake = Spring(response: 0.3, dampingRatio: 0.85)
    /// The stretch under the finger.
    static let pull = Spring(response: 0.1, dampingRatio: 1)
    /// A pull let go: the plate springs back and rings once.
    static let release = Spring(response: 0.34, dampingRatio: 0.5)
    /// The boost breaking through: the plate snaps open with an overshoot.
    static let snap = Spring(response: 0.36, dampingRatio: 0.58)
    /// The flash of the break dying away.
    static let flash = Spring(response: 0.55, dampingRatio: 1)
    /// The stop at the panel's ceiling coming up: slow, so the moment the headroom takes to open does not show it.
    static let limit = Spring(response: 0.9, dampingRatio: 1)
    /// Everything else, and every move under Reduce Motion: no overshoot.
    static let settle = Spring(response: 0.3, dampingRatio: 1)
    /// The way in: quick, since a finger on the edge should see the level at once (it reads within about 80 ms
    /// and is sharp by about 120). Nothing in it can overshoot.
    static let enter = Spring(response: 0.22, dampingRatio: 1)
    /// The way out, calmer, so the dissolve shows; and the way out when the HUD has to go at once.
    static let leave = Spring(response: 0.3, dampingRatio: 1)
    static let leaveNow = Spring(response: 0.14, dampingRatio: 1)
}

// MARK: - Motion

/// One animated number. Re-aiming keeps the value and its velocity.
struct SpringValue {
    private var spring = HUDSprings.settle
    private var origin: Double
    private var velocity = 0.0
    private var start: TimeInterval = 0
    private(set) var target: Double

    init(_ value: Double = 0) {
        origin = value
        target = value
    }

    /// A spring at rest is exactly at its target, so what is drawn from it stops changing.
    func value(at time: TimeInterval) -> Double {
        if isSettled(at: time) { return target }
        return origin + spring.value(target: target - origin, initialVelocity: velocity, time: max(0, time - start))
    }

    func isSettled(at time: TimeInterval) -> Bool {
        (origin == target && velocity == 0) || time - start >= spring.settlingDuration
    }

    mutating func aim(at target: Double, with spring: Spring, time: TimeInterval) {
        guard target != self.target || spring != self.spring else { return }
        let value = value(at: time)
        velocity =
            isSettled(at: time)
            ? 0
            : self.spring.velocity(target: self.target - origin, initialVelocity: velocity, time: max(0, time - start))
        origin = value
        self.target = target
        self.spring = spring
        start = time
    }

    mutating func set(_ value: Double) {
        origin = value
        target = value
        velocity = 0
    }
}

/// Everything in the HUD that moves, as springs aimed at the latest state.
struct HUDMotion {
    /// The moving values at one instant.
    struct Frame {
        /// Fill of the bar, 0...1.
        var level = 0.0
        /// 0 at rest (a finger on the edge), 1 lit (the level is changing).
        var lit = 1.0
        /// The pull past the top, 0...1; dips below 0 while a released pull rings.
        var stretch = 0.0
        /// 0 in the normal range, 1 once the boost has broken through; overshoots on the snap.
        var boosted = 0.0
        /// Position inside the boost range, 0...1.
        var boost = 0.0
        /// 1 at the moment the boost breaks through, dying away after it.
        var flash = 0.0
        var muted = 0.0
        /// Where the wall stands, as a level: the top of the range, or a headphone limit inside it.
        var wall = 1.0
        /// 1 while a headphone limit applies.
        var capped = 0.0
        /// 1 while the boost asks for more than the panel can show right now.
        var limited = 0.0
        /// 0 out of sight, 1 in view; the way in and out runs between them.
        var presence = 1.0
    }

    private var level = SpringValue()
    private var lit = SpringValue(1)
    private var stretch = SpringValue()
    private var boosted = SpringValue()
    private var boost = SpringValue()
    private var flash = SpringValue()
    private var muted = SpringValue()
    private var capped = SpringValue()
    private var limited = SpringValue()
    private var presence = SpringValue()
    private var wall = 1.0

    func frame(at time: TimeInterval) -> Frame {
        Frame(
            level: level.value(at: time), lit: lit.value(at: time), stretch: stretch.value(at: time),
            boosted: boosted.value(at: time), boost: boost.value(at: time), flash: flash.value(at: time),
            muted: muted.value(at: time), wall: wall, capped: capped.value(at: time),
            limited: limited.value(at: time), presence: min(max(presence.value(at: time), 0), 1))
    }

    func isSettled(at time: TimeInterval) -> Bool {
        [level, lit, stretch, boosted, boost, flash, muted, capped, limited, presence]
            .allSatisfy { $0.isSettled(at: time) }
    }

    /// True once a HUD on its way out has nothing left to see.
    func isGone(at time: TimeInterval) -> Bool {
        presence.target == 0 && presence.value(at: time) < 0.01
    }

    /// Into view, from wherever a way out had got to.
    mutating func appear(time: TimeInterval) {
        presence.aim(at: 1, with: HUDSprings.enter, time: time)
    }

    mutating func leave(quickly: Bool, time: TimeInterval) {
        presence.aim(at: 0, with: quickly ? HUDSprings.leaveNow : HUDSprings.leave, time: time)
    }

    /// Out of sight at once: the next way in starts from nothing.
    mutating func vanish() {
        presence.set(0)
    }

    /// Aims at a state. Not animated, the values are there at once: a HUD coming up shows the level, it does not
    /// run up to it. `calm` is Reduce Motion: the same moves without overshoot.
    mutating func aim(at state: HUDState, animated: Bool, calm: Bool, time: TimeInterval) {
        let level = min(max(state.level, 0), 1)
        let lit = state.phase == .adjusting ? 1.0 : 0.0
        let muted = state.muted ? 1.0 : 0.0
        // Once the boost is through, the pull is spent.
        let pull = state.boost == nil ? min(max(state.stretch, 0), 1) : 0
        let capped = state.cap == nil ? 0.0 : 1.0
        let limited = HUDReadout.isLimited(state) ? 1.0 : 0.0
        // The mark stays where the wall last stood while a pull that was let go rings out.
        if let cap = state.cap { wall = min(max(cap, 0), 1) } else if pull > 0 || !animated { wall = 1 }
        guard animated else {
            self.level.set(level)
            self.lit.set(lit)
            self.muted.set(muted)
            self.capped.set(capped)
            self.limited.set(limited)
            stretch.set(pull)
            boosted.set(state.boost == nil ? 0 : 1)
            boost.set(min(max(state.boost ?? 0, 0), 1))
            flash.set(0)
            return
        }
        let follow = HUDSprings.follow(state.action)
        self.level.aim(at: level, with: follow, time: time)
        self.lit.aim(at: lit, with: calm ? HUDSprings.settle : HUDSprings.wake, time: time)
        self.muted.aim(at: muted, with: HUDSprings.settle, time: time)
        self.capped.aim(at: capped, with: HUDSprings.settle, time: time)
        self.limited.aim(at: limited, with: limited > 0 ? HUDSprings.limit : HUDSprings.settle, time: time)

        if let position = state.boost.map({ min(max($0, 0), 1) }) {
            if boosted.target == 1 {
                // Inside the boost the plate follows the finger like the fill does. Where the reading has stopped
                // at the panel's ceiling the plate stops opening too: it can come back, not go on.
                if limited == 0 || position < boost.target { boost.aim(at: position, with: follow, time: time) }
            } else {
                // The break: the plate opens to where the boost starts, and flashes. A plate still closing from
                // the last boost moves there; a closed one is there at once.
                if boosted.value(at: time) > 0.02 {
                    boost.aim(at: position, with: follow, time: time)
                } else {
                    boost.set(position)
                }
                boosted.aim(at: 1, with: calm ? HUDSprings.settle : HUDSprings.snap, time: time)
                flash.set(1)
                flash.aim(at: 0, with: HUDSprings.flash, time: time)
            }
            stretch.aim(at: 0, with: calm ? HUDSprings.settle : HUDSprings.snap, time: time)
        } else {
            boosted.aim(at: 0, with: HUDSprings.settle, time: time)
            let back = calm ? HUDSprings.settle : HUDSprings.release
            stretch.aim(at: pull, with: pull > 0 ? HUDSprings.pull : back, time: time)
        }
    }
}

/// The plate's outline at one instant: its normal size, stretched to the right by a pull, or opened by the boost.
struct HUDGeometry: Equatable {
    /// Width added on the right; a little below zero while a released pull rings.
    var reach: CGFloat
    /// How much the plate thins, top and bottom.
    var squeeze: CGFloat

    var width: CGFloat { HUDMetrics.plate.width + reach }

    init(frame: HUDMotion.Frame) {
        let pull = min(max(frame.stretch, 0), 1)
        // Eased like a band under tension: the first of the pull moves the most, the rest resists.
        let eased = frame.stretch >= 0 ? sin(pull * .pi / 2) : frame.stretch
        let opened = frame.boosted * (HUDMetrics.boostOpen + HUDMetrics.boostGrow * frame.boost)
        // In half points, whole pixels on a Retina panel. The end of a spring's way, too small to see, then
        // changes nothing, and the glass that follows this outline is left alone that much sooner.
        reach = Self.snapped(min(max(HUDMetrics.pullTravel * eased + opened, -6), HUDMetrics.maxReach))
        squeeze = Self.snapped(HUDMetrics.pullSqueeze * min(max(eased, 0), 1))
    }

    private static func snapped(_ value: CGFloat) -> CGFloat {
        (value * 2).rounded() / 2
    }
}

/// What the island is showing, or turning into.
enum IslandFace: Equatable {
    case level, card
}

/// The island's outline at one instant, in the panel, top left origin: the level plate, the card, or a shape
/// between the two while it turns from one into the other.
struct IslandOutline: Equatable {
    var rect: CGRect
    var radius: CGFloat

    var path: Path { RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect) }

    static func level(_ plate: HUDGeometry) -> IslandOutline {
        IslandOutline(
            rect: CGRect(
                x: HUDMetrics.levelOrigin.x, y: HUDMetrics.levelOrigin.y + plate.squeeze, width: max(plate.width, 1),
                height: HUDMetrics.plate.height - plate.squeeze * 2),
            radius: HUDMetrics.cornerRadius)
    }

    static let card = IslandOutline(rect: HUDMetrics.cardBox, radius: CardMetrics.cornerRadius)

    /// The outline `morph` of the way from the level to the card. The bottom edge stays where it is, the corners
    /// round out as the plate grows, and the spring's small overshoot carries the size a point or two past the
    /// card's before it settles. Under Reduce Motion the shape does not move: it changes at the midpoint, while
    /// the island has faded out.
    static func between(_ plate: HUDGeometry, morph: Double, calm: Bool) -> IslandOutline {
        let from = level(plate)
        if calm { return morph < 0.5 ? from : card }
        guard morph > 0.0005 else { return from }
        let t = CGFloat(morph)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { snapped(a + (b - a) * t) }
        let to = card
        let bottom = mix(from.rect.maxY, to.rect.maxY)
        let height = mix(from.rect.height, to.rect.height)
        return IslandOutline(
            rect: CGRect(
                x: mix(from.rect.minX, to.rect.minX), y: bottom - height, width: mix(from.rect.width, to.rect.width),
                height: height),
            radius: min(mix(from.radius, to.radius), height / 2))
    }

    /// In half points: whole pixels on a Retina panel, and an outline that has stopped moving stops changing.
    private static func snapped(_ value: CGFloat) -> CGFloat {
        (value * 2).rounded() / 2
    }
}

/// The moving values of the island at one instant, beside the level's own.
struct IslandFrame {
    /// 0 the level, 1 the card; a little past either end while the spring overshoots.
    var morph = 0.0
    var outline: IslandOutline
    /// How much of the level and of the card is in view.
    var levelShare = 1.0
    var cardShare = 0.0
    /// Under Reduce Motion the island fades out and back in as it changes face; 1 otherwise.
    var dip = 1.0

    init(plate: HUDGeometry, morph: Double, calm: Bool) {
        self.morph = morph
        outline = .between(plate, morph: morph, calm: calm)
        if calm {
            levelShare = morph < 0.5 ? 1 : 0
            cardShare = morph < 0.5 ? 0 : 1
            dip = min(abs(1 - 2 * morph), 1)
        } else {
            // The two cross in the middle of the way, both still out of focus, and the same way back: a turn that
            // reverses in flight changes no share at once. The card comes in as the plate opens around it.
            levelShare = 1 - ramp(morph, 0.15, 0.55)
            cardShare = ramp(morph, 0.35, 0.95)
        }
    }
}

/// What the HUD view draws.
@MainActor @Observable final class HUDModel {
    /// What is on show. The drawing does not observe this or the reading: touches arrive between the display's
    /// frames, and a drawing that followed them too would be made twice a frame. It follows the clock alone, so
    /// whoever changes either starts the stage's frame clock.
    @ObservationIgnored private(set) var state = HUDState(action: .volume, level: 0)
    /// The luminance on show: a whole number of nits, nil when unknown.
    @ObservationIgnored private(set) var nits: Int?
    /// The instant the springs are read at; the panel's display link moves it forward every frame.
    var clock: TimeInterval = 0
    /// Reduce Motion: every spring without overshoot, and no blur on the way in and out. The stretch stays, since
    /// it follows the finger.
    var calm = false
    /// The glass the plate is made of, as far as the drawing is concerned: how dark a plate without glass is, and
    /// the scrim.
    var recipe = GlassRecipe.of(.dock)
    @ObservationIgnored private(set) var motion = HUDMotion()
    /// The face the island shows or is turning into, and the spring between the two.
    @ObservationIgnored private(set) var face = IslandFace.level
    @ObservationIgnored private var morph = SpringValue()
    /// The song card's faces and their moves.
    @ObservationIgnored private(set) var deck = CardDeck()

    var frame: HUDMotion.Frame { motion.frame(at: clock) }
    var geometry: HUDGeometry { HUDGeometry(frame: frame) }
    var island: IslandFrame { IslandFrame(plate: geometry, morph: morph.value(at: clock), calm: calm) }
    var cards: CardDeck.Frame { deck.frame(at: clock) }

    func isSettled(at time: TimeInterval) -> Bool {
        motion.isSettled(at: time) && morph.isSettled(at: time) && deck.isSettled(at: time)
    }

    /// Turns the island to the level or the card: with the spring when the island is in view, at once otherwise.
    func turn(to face: IslandFace, animated: Bool, time: TimeInterval = CACurrentMediaTime()) {
        self.face = face
        let target = face == .card ? 1.0 : 0
        guard animated else { return morph.set(target) }
        morph.aim(
            at: target, with: calm ? HUDSprings.settle : face == .card ? CardSprings.morph : CardSprings.yield,
            time: time)
    }

    /// Puts a song card on the deck; see `CardDeck.receive`.
    func receive(_ card: TrackCard, replacing: Bool, time: TimeInterval = CACurrentMediaTime(), age: TimeInterval) {
        deck.receive(card, replacing: replacing, calm: calm, time: time, age: age)
    }

    func appear(time: TimeInterval = CACurrentMediaTime()) {
        motion.appear(time: time)
    }

    func leave(quickly: Bool, time: TimeInterval = CACurrentMediaTime()) {
        motion.leave(quickly: quickly, time: time)
    }

    /// The card's words and cover go before the plate does.
    func fadeCard(time: TimeInterval = CACurrentMediaTime()) {
        guard !calm else { return }
        deck.fade(time: time)
    }

    func vanish() {
        motion.vanish()
    }

    func show(_ next: HUDState, animated: Bool, time: TimeInterval = CACurrentMediaTime()) {
        motion.aim(at: next, animated: animated, calm: calm, time: time)
        // A HUD coming up shows the reading as sent; one already up holds its number against small changes.
        nits = HUDReadout.nits(for: next, shown: animated ? nits : nil)
        state = next
    }

    /// Lets go of a pull nobody holds any more: the plate springs back.
    func relax(time: TimeInterval = CACurrentMediaTime()) {
        guard state.stretch > 0, state.boost == nil else { return }
        var next = state
        next.stretch = 0
        show(next, animated: true, time: time)
    }

    /// A fresher reading of the panel for the brightness HUD already up. True when the number changed.
    func refresh(nits raw: Double) -> Bool {
        guard state.action == .brightness, state.boost == nil else { return false }
        let reading = HUDReadout.steady(raw, shown: nits)
        guard nits != reading else { return false }
        nits = reading
        return true
    }
}

// MARK: - Value

/// The value in digits and in words.
enum HUDReadout {
    /// Nits in fifties (tens under 100), as the engine sends them. A reading taken here has to leave the number on
    /// show by most of a step before the number changes, so it never flickers between two steps.
    static func steady(_ raw: Double, shown: Int?) -> Int {
        // The smaller of the two steps: a reading leaving 100 for the tens below must not stay on 100 down to 63.
        let step = min(NitsReadout.step(at: Double(shown ?? 0)), NitsReadout.step(at: raw))
        if let shown, abs(raw - Double(shown)) < 0.75 * step { return shown }
        return Int(NitsReadout.rounded(raw))
    }

    /// The panel's ceiling in the steps the reading is shown in, rounded down: never more than the panel can do.
    static func ceiling(for state: HUDState) -> Int? {
        guard state.boost != nil, let ceiling = state.ceiling else { return nil }
        return Int(NitsReadout.roundedDown(ceiling))
    }

    /// The reading for a brightness state: in fifties, held steady, never past the panel's ceiling.
    static func nits(for state: HUDState, shown: Int?) -> Int? {
        guard state.action == .brightness, let raw = state.nits else { return nil }
        let reading = steady(raw, shown: shown)
        return ceiling(for: state).map { min(reading, $0) } ?? reading
    }


    /// True when the boost asks for more than the panel can show right now.
    static func isLimited(_ state: HUDState) -> Bool {
        guard let limit = ceiling(for: state), let nits = state.nits else { return false }
        return nits >= Double(limit)
    }

    /// Volume is a whole number out of 100 with nothing after it. Brightness is nits; a percentage only when the
    /// panel's luminance is not known.
    static func value(for state: HUDState, nits: Int?) -> (number: String, unit: String?) {
        if state.action == .brightness, let nits { return ("\(nits)", "nits") }
        return ("\(Int((min(max(state.level, 0), 1) * 100).rounded()))", nil)
    }

    static func caption(for state: HUDState) -> String {
        state.action == .brightness ? "No built-in display" : "Output volume is fixed"
    }

    /// What VoiceOver says.
    static func spoken(for state: HUDState, nits: Int?) -> String {
        let name = state.action == .brightness ? "Brightness" : "Volume"
        guard state.available else { return caption(for: state) }
        if state.muted { return "\(name) muted" }
        let value = value(for: state, nits: nits)
        switch (state.action, value.unit) {
        case (.brightness, .some):
            let limit = isLimited(state) ? ", the most the display can show now" : ""
            let note = state.note.map { ", boost unavailable: \($0.lowercased())" } ?? ""
            return "\(name) \(state.boost == nil ? "" : "boost ")\(value.number) nits\(limit)\(note)"
        case (.brightness, .none): return "\(name) \(value.number) percent"
        default: return "\(name) \(value.number)"
        }
    }
}

// MARK: - View

/// The way in and out. The HUD materialises where it stands and dissolves there: opacity and blur from one spring,
/// at its own size, and nothing slides. The blur is strong at first and falls away fast, so it is done well before
/// the opacity is full: the level reads within 80 ms and nothing snaps into place at the end. The glass it is made
/// of cannot blur, so the plate comes out of a soft shape of itself, drawn, which gives way to the glass as it
/// comes into focus.
enum HUDEntry {
    /// The window's opacity for a presence of 0...1. It runs ahead of the spring, so a touch shows at once.
    static func opacity(_ presence: Double) -> Double {
        1 - pow(1 - min(max(presence, 0), 1), 1.6)
    }

    /// The blur over the plate and what it carries. Eased out, so the strong blur of the first frames is soon gone.
    static func blur(_ presence: Double) -> CGFloat {
        let away = away(presence)
        return HUDMetrics.entryBlur * CGFloat(away * away)
    }

    /// How much of the plate is its own sharp self, the glass, rather than the soft shape it comes out of: 0 out of
    /// sight, 1 from the point where the HUD is sharp, eased at both ends.
    static func solidity(_ presence: Double) -> Double {
        let t = ramp(presence, HUDMetrics.entrySolid, HUDMetrics.entrySharp)
        return t * t * (3 - 2 * t)
    }

    /// 1 out of sight, 0 from the point where the HUD is sharp.
    private static func away(_ presence: Double) -> Double {
        max(0, 1 - min(max(presence, 0), 1) / HUDMetrics.entrySharp)
    }
}

/// What the plate is made of.
enum HUDSurface {
    /// System glass, tinted black inside; the drawing adds only the scrim behind the content.
    case glass
    /// One flat fill as dark as the glass's tint, where glass cannot draw (snapshots). It shows the tint and the
    /// scrim; what a private variant adds of its own, and the bending, only the screen shows.
    case flat
    /// Opaque, for Reduce Transparency.
    case solid
}

/// The HUD's drawing: the scrim behind the content, and the level or the card on it, in one canvas the size of the
/// panel. The frame is fixed and the view tree never changes, so a new frame is a new drawing and never a new
/// layout. It is drawn when the model's clock moves and at no other time: once for every frame of the display,
/// however many states arrive in between.
struct HUDView: View {
    let model: HUDModel
    /// Draws the opaque plate whatever the system setting says, for snapshots.
    var solid = false

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let painter = HUDPainter(
            state: model.state, nits: model.nits, frame: model.frame, island: model.island, cards: model.cards,
            surface: solid || reduceTransparency ? .solid : SnapshotMode.flatGlass ? .flat : .glass,
            recipe: model.recipe, sharp: contrast == .increased, calm: model.calm)
        Canvas { context, _ in painter.draw(in: &context) }
            .frame(width: HUDMetrics.panel.width, height: HUDMetrics.panel.height)
            // The glyph's size.
            .font(.system(size: 14.5, weight: .semibold))
            .environment(\.colorScheme, .dark)
            .accessibilityHidden(true)
    }
}

/// Measuring and placing type in the canvas.
enum HUDText {
    /// Room enough to measure a line of type in without it wrapping.
    static let room = CGSize(width: 2000, height: 200)

    /// The nearest whole pixel. A laid-out view sits on whole pixels; type or a thin line drawn between them
    /// turns soft.
    static func snapped(_ value: CGFloat, in context: GraphicsContext) -> CGFloat {
        let scale = max(context.environment.displayScale, 1)
        return (value * scale).rounded() / scale
    }
}

/// One frame of the HUD, drawn into the panel's canvas: the plate, and on it the level (a small glyph, the bar with
/// its bloom, and the value) or the song card, or both while the island turns from one into the other. Everything
/// that moves is a number in a frame; nothing here is laid out.
private struct HUDPainter {
    var state: HUDState
    var nits: Int?
    var frame: HUDMotion.Frame
    var island: IslandFrame
    var cards: CardDeck.Frame
    var surface: HUDSurface
    var recipe: GlassRecipe
    var sharp: Bool
    /// Reduce Motion: the way in and out is opacity alone.
    var calm: Bool

    func draw(in context: inout GraphicsContext) {
        let plate = HUDGeometry(frame: frame)
        // On the way in and out the plate and everything on it are out of focus together. Reduce Motion: opacity
        // alone, which the window's carries.
        let haze = calm ? 0 : HUDEntry.blur(frame.presence)
        paintPlate(
            in: &context, outline: island.outline, haze: haze,
            solidity: calm ? 1 : HUDEntry.solidity(frame.presence))
        if island.levelShare > 0.01 {
            // The level plate's box in the panel, at its full height; a pull takes a little off the top and bottom.
            let box = CGRect(
                origin: HUDMetrics.levelOrigin, size: CGSize(width: max(plate.width, 1), height: HUDMetrics.plate.height))
            let share = island.levelShare
            let blur = max(haze, calm ? 0 : HUDMetrics.morphBlur * CGFloat(1 - share))
            if blur <= 0.05, share > 0.999 {
                paintContents(in: &context, box: box, reach: plate.reach)
            } else {
                // What the plate carries is out of focus, as one picture.
                var soft = context
                soft.opacity = share
                if blur > 0.05 { soft.addFilter(.blur(radius: blur)) }
                soft.drawLayer { paintContents(in: &$0, box: box, reach: plate.reach) }
            }
        }
        if island.cardShare > 0.01 {
            var card = context
            card.clip(to: island.outline.path)
            SongCardPainter(deck: cards, share: island.cardShare, haze: haze, calm: calm, sharp: sharp)
                .draw(in: &card, box: HUDMetrics.cardBox)
        }
    }

    private func paintContents(in context: inout GraphicsContext, box: CGRect, reach: CGFloat) {
        paintGlyph(in: &context, box: box)
        let start = box.minX + HUDMetrics.leading + HUDMetrics.glyphBox + HUDMetrics.glyphGap
        guard state.available else {
            let caption = context.resolve(
                Text(HUDReadout.caption(for: state))
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.62)))
            let size = caption.measure(in: Self.room)
            let top = snapped(box.midY - size.height / 2, in: context)
            return context.draw(caption, in: CGRect(origin: CGPoint(x: start, y: top), size: size))
        }
        // The value's slot is fixed, so the bar never changes length while a number grows a digit.
        let value = HUDReadout.value(for: state, nits: nits)
        let slot =
            state.note != nil ? HUDMetrics.noteWidth : value.unit == nil ? HUDMetrics.numberWidth : HUDMetrics.nitsWidth
        let end = box.maxX - HUDMetrics.trailing - slot - HUDMetrics.valueGap
        paintBar(in: &context, from: start, to: end, y: box.midY, reach: reach)
        if let note = state.note {
            paintNote(note, in: &context, box: box)
        } else {
            paintValue(value, in: &context, box: box)
        }
    }

    private static let room = HUDText.room

    private func snapped(_ value: CGFloat, in context: GraphicsContext) -> CGFloat {
        HUDText.snapped(value, in: context)
    }

    /// Small and quiet. The speaker's waves fill with the level; the sun warms with the boost.
    private func paintGlyph(in context: inout GraphicsContext, box: CGRect) {
        let symbol: String
        var variable: Double?
        switch state.action {
        case .brightness: symbol = "sun.max.fill"
        default:
            let silent = state.muted || !state.available
            symbol = silent ? "speaker.slash.fill" : "speaker.wave.3.fill"
            variable = silent ? nil : state.level
        }
        let opacity = state.available ? 0.56 + 0.36 * min(max(frame.lit, 0), 1) : 0.45
        var glyph = context.resolve(
            Image(systemName: symbol, variableValue: variable).symbolRenderingMode(.hierarchical))
        glyph.shading = .color(HUDTone.white.mixed(with: .warm, min(max(frame.boosted, 0), 1) * 0.85).color(opacity))
        let origin = CGPoint(
            x: snapped(box.minX + HUDMetrics.leading + (HUDMetrics.glyphBox - glyph.size.width) / 2, in: context),
            y: snapped(box.midY - glyph.size.height / 2, in: context))
        context.draw(glyph, in: CGRect(origin: origin, size: glyph.size))
    }

    /// The number updates the moment the level does, with no rolling digits: at 120 updates a second a transition
    /// would smear. Tabular digits, set against the right end of a fixed slot, keep it from shifting.
    private func paintValue(_ value: (number: String, unit: String?), in context: inout GraphicsContext, box: CGRect) {
        let opacity = (0.84 + 0.16 * min(max(frame.lit, 0), 1)) * (1 - 0.6 * min(max(frame.muted, 0), 1))
        let tone = HUDTone.white.mixed(with: .warm, min(max(frame.boosted, 0), 1) * 0.3)
        let number = context.resolve(
            Text(value.number)
                .font(.system(size: 16.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tone.color(opacity)))
        let size = number.measure(in: Self.room)
        let top = snapped(box.midY - size.height / 2, in: context)
        var right = box.maxX - HUDMetrics.trailing
        if let unit = value.unit {
            let text = Text(unit).foregroundStyle(.white.opacity(sharp ? 0.8 : 0.46))
            let label = context.resolve(text.font(.system(size: 11, weight: .medium, design: .rounded)))
            let width = label.measure(in: Self.room)
            // The unit sits on the number's baseline.
            let origin = CGPoint(
                x: snapped(right - width.width, in: context),
                y: top + number.firstBaseline(in: Self.room) - label.firstBaseline(in: Self.room))
            context.draw(label, in: CGRect(origin: origin, size: width))
            right -= width.width + 3
        }
        let left = snapped(right - size.width, in: context)
        context.draw(number, in: CGRect(origin: CGPoint(x: left, y: top), size: size))
    }

    /// A short reason the boost stays off, in the warm tone, right-aligned where the reading would be.
    private func paintNote(_ note: String, in context: inout GraphicsContext, box: CGRect) {
        let label = context.resolve(
            Text(note).font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(HUDTone.warm.color(0.9)))
        let size = label.measure(in: Self.room)
        let origin = CGPoint(
            x: snapped(box.maxX - HUDMetrics.trailing - size.width, in: context),
            y: snapped(box.midY - size.height / 2, in: context))
        context.draw(label, in: CGRect(origin: origin, size: size))
    }

    /// The plate under the content. Over glass only the scrim: a soft dark behind the content that fades out well
    /// inside the rim, so the rim shows the desktop bending. Without glass, the plate itself.
    ///
    /// On the way in and out the plate is out of focus: `solidity` of it is the plate as it stands (the glass, whose
    /// opacity the stage sets to the same share, or the plate drawn here), the rest a soft shape of it as dark as
    /// the glass, blurred by `haze`. The scrim blurs with it.
    private func paintPlate(
        in context: inout GraphicsContext, outline: IslandOutline, haze: CGFloat, solidity: Double
    ) {
        let shape = outline.path
        let box = outline.rect
        let top = CGPoint(x: box.midX, y: box.minY)
        let body = surface == .solid ? Color(white: 0.055) : .black.opacity(recipe.tint)
        if solidity < 0.999 {
            var veil = context
            veil.opacity = 1 - solidity
            if haze > 0.05 { veil.addFilter(.blur(radius: haze)) }
            veil.fill(shape, with: .color(body))
        }
        var plate = context
        plate.opacity = solidity
        if solidity > 0.001, surface != .glass { plate.fill(shape, with: .color(body)) }
        if surface != .solid {
            let room = box.insetBy(dx: HUDMetrics.scrimInset.width, dy: HUDMetrics.scrimInset.height)
            if room.width > 0, room.height > 0 {
                var scrim = context
                scrim.addFilter(.blur(radius: HUDMetrics.scrimBlur + haze))
                scrim.fill(
                    RoundedRectangle(cornerRadius: min(room.height / 2, 14), style: .continuous).path(in: room),
                    with: .color(.black.opacity(recipe.scrim)))
            }
        }
        guard solidity > 0.001 else { return }
        // Glass draws its own light along the rim; a flat plate gets a little from above, fading by the middle.
        if surface != .glass {
            plate.fill(
                shape,
                with: .linearGradient(
                    Gradient(colors: [.white.opacity(0.075), .white.opacity(0)]), startPoint: top,
                    endPoint: CGPoint(x: box.midX, y: min(box.minY + 22, box.midY))))
        }
        // The boost lights the plate's far end from within.
        let heat =
            (min(max(frame.boosted, 0), 1) * (0.35 + 0.65 * frame.boost) + 0.5 * frame.flash) * island.levelShare
        if heat > 0.005 {
            plate.fill(
                shape,
                with: .radialGradient(
                    Gradient(colors: [HUDTone.warm.color(0.15 * heat), HUDTone.warm.color(0)]),
                    center: CGPoint(x: box.maxX, y: box.midY), startRadius: 0, endRadius: 130))
        }
        // Without glass there is no rim, and a black plate on a black window needs one.
        if surface != .glass || sharp {
            let width: CGFloat = sharp ? 1 : 0.75
            plate.stroke(
                RoundedRectangle(cornerRadius: max(outline.radius - width / 2, 0), style: .continuous)
                    .path(in: box.insetBy(dx: width / 2, dy: width / 2)),
                with: .linearGradient(
                    Gradient(colors: [.white.opacity(sharp ? 0.6 : 0.2), .white.opacity(sharp ? 0.4 : 0.07)]),
                    startPoint: top, endPoint: CGPoint(x: box.midX, y: box.maxY)), lineWidth: width)
        }
    }

    /// The bar: one continuous line of light on a faint track. Where the plate has reached past its normal size, a
    /// mark stays where the range ends and the line runs on beyond it.
    private func paintBar(
        in context: inout GraphicsContext, from start: CGFloat, to end: CGFloat, y: CGFloat, reach: CGFloat
    ) {
        let bar = BarLayout(width: end - start, frame: frame, action: state.action, reach: reach)
        // The line lies on whole pixels; everything else about the bar is centred on it.
        let middle = snapped(y - bar.thickness / 2, in: context) + bar.thickness / 2
        func line(_ length: CGFloat, _ height: CGFloat) -> Path {
            Capsule().path(in: CGRect(x: start, y: middle - height / 2, width: length, height: height))
        }
        context.fill(line(bar.width, bar.thickness), with: .color(.white.opacity(sharp ? 0.3 : 0.14)))
        // The colour belongs to the place, not to the fill: white up to the mark, warming beyond it, so the tip
        // turns warmer the further the boost reaches.
        let light = GraphicsContext.Shading.linearGradient(
            Gradient(stops: bar.stops), startPoint: CGPoint(x: start, y: middle),
            endPoint: CGPoint(x: start + bar.width, y: middle))
        // The bloom: the lit line again, thicker, blurred and fainter each time, added to the plate as light. It
        // is even along the line and is not cut to the plate: what is left of it at the edge runs out past it.
        if bar.glow > 0.01, bar.fill > 0.5 {
            for lobe in HUDMetrics.bloom {
                var glow = context
                glow.blendMode = .plusLighter
                glow.opacity = min(lobe.strength * bar.glow, 1)
                glow.addFilter(.blur(radius: lobe.blur))
                glow.fill(line(bar.fill, bar.thickness + lobe.spread * 2), with: light)
            }
        }
        var lit = context
        lit.opacity = bar.fillOpacity
        lit.fill(line(bar.fill, bar.thickness), with: light)
        // The wall: where the normal range ends, or the headphone limit inside it.
        if bar.markOpacity > 0.01 {
            let mark = CGRect(
                x: start + bar.mark - 0.75, y: middle - bar.markHeight / 2, width: 1.5, height: bar.markHeight)
            context.fill(Capsule().path(in: mark), with: .color(.white.opacity(0.62 * bar.markOpacity)))
        }
        // The stop: the panel cannot show more than this right now.
        if bar.stopOpacity > 0.01 {
            let stop = CGRect(x: start + bar.width - 1.5, y: middle - 5, width: 1.5, height: 10)
            context.fill(Capsule().path(in: stop), with: .color(HUDTone.warm.color(0.9 * bar.stopOpacity)))
        }
    }
}

/// The bar's measures for one frame.
private struct BarLayout {
    var width: CGFloat
    var fill: CGFloat
    var mark: CGFloat
    var thickness: CGFloat
    var markHeight: CGFloat
    var markOpacity: Double
    var stopOpacity: Double
    var fillOpacity: Double
    /// The bloom's strength, 0 at rest and 1 lit at the top of the range; more in the boost.
    var glow: Double
    var stops: [Gradient.Stop]

    init(width: CGFloat, frame: HUDMotion.Frame, action: EdgeAction, reach: CGFloat) {
        let lit = min(max(frame.lit, 0), 1.2)
        let muted = min(max(frame.muted, 0), 1)
        let pull = min(max(frame.stretch, 0), 1)
        let level = min(max(frame.level, 0), 1)
        let past = max(reach, 0)
        self.width = max(width, 1)
        fill = self.width * level
        // The bar stretches with the plate; the wall stays where it stands on the bar's normal length.
        mark = (self.width - past) * min(max(frame.wall, 0), 1)
        thickness =
            (HUDMetrics.restingBar + (HUDMetrics.litBar - HUDMetrics.restingBar) * lit)
            * (1 - HUDMetrics.pullThinning * pull)
        // Quiet while the limit only applies, full once something pushes against it.
        let strain = min(1, Double(past) / 5)
        markHeight = 7 + 3 * strain
        markOpacity = max(strain, 0.5 * min(max(frame.capped, 0), 1))
        // Only the second half of the slow rise shows, so a ceiling that lifts within a moment never does.
        stopOpacity = min(max((frame.limited - 0.5) * 2, 0), 1)
        fillOpacity = (0.62 + 0.34 * min(lit, 1)) * (1 - 0.72 * muted)
        // The bloom comes with the slide and grows with the level; the boost and the flash of its break add to it.
        let boost = min(max(frame.boosted, 0), 1) * frame.boost
        let rise = HUDMetrics.bloomFloor + (1 - HUDMetrics.bloomFloor) * level
        glow = min(lit, 1) * (1 - muted) * (rise + (action == .brightness ? 0.2 * boost + 0.5 * frame.flash : 0))
        // Only brightness has somewhere warmer to go; volume past the top is the same white under strain.
        let warmth = action == .brightness ? Double(past / HUDMetrics.warmSpan) : 0
        stops = [
            .init(color: .white, location: 0), .init(color: .white, location: min(max(mark / self.width, 0), 1)),
            .init(color: HUDTone.white.mixed(with: .warm, warmth).color(), location: 1),
        ]
    }
}

/// The tones of the light: white, the warm white the boost glows in, and a song cover's colour.
struct HUDTone {
    var red: Double
    var green: Double
    var blue: Double

    static let white = HUDTone(red: 1, green: 1, blue: 1)
    static let warm = HUDTone(red: 1, green: 0.76, blue: 0.4)

    func mixed(with other: HUDTone, _ share: Double) -> HUDTone {
        let t = min(max(share, 0), 1)
        return HUDTone(
            red: red + (other.red - red) * t, green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t)
    }

    func color(_ opacity: Double = 1) -> Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }
}

// MARK: - Glass

/// What the plate's glass is made of for each look the settings offer, and how dark the drawing makes it. The
/// tints and scrims are a first setting, to be judged on the screen: a variant adds a tint of its own, which a
/// snapshot cannot show.
struct GlassRecipe: Equatable {
    /// The private variant, by its number; nil for the public clear style.
    var variant: Int?
    /// The backdrop under the glass under a light, even blur of our own instead of the system's banded one, so what
    /// the rim bends reads as the desktop, not as haze, while the desktop under the middle stays in the background.
    var sharp: Bool
    /// The black inside the glass.
    var tint: Double
    /// The extra dark behind the content, so white type reads over a white page.
    var scrim: Double

    static func of(_ look: GlassLook) -> GlassRecipe {
        switch look {
        // The Dock's variant. On macOS 27.2 it is the very material the public clear style uses (the same backdrop
        // filter, value for value): what sets this look apart is the lightly blurred backdrop, under which the rim's
        // bend (inner refraction -28.6 over a band of 15.8) shows. Over a clear backdrop the content needs more scrim.
        case .dock: GlassRecipe(variant: 2, sharp: true, tint: 0.5, scrim: 0.62)
        // The loupe: no blur at all, a narrow bend at the edge and a little colour fringing. Dark from the tint.
        case .lens: GlassRecipe(variant: 20, sharp: false, tint: 0.5, scrim: 0.6)
        case .clear: GlassRecipe(variant: nil, sharp: false, tint: 0.55, scrim: 0.55)
        }
    }
}

/// The private side of the system glass: its variant, its subdued state and the blur of the backdrop it bends.
/// Every key is used only when the view or the filter answers it, with the type expected; anything missing is left
/// as the system draws it and logged once. Nothing here can do more than change how the glass looks.
@MainActor enum GlassTuning {
    private static let log = Logger(subsystem: "com.tavsan.kenar", category: "hud")
    private static var noted: Set<String> = []

    /// Logs a finding about the glass, once a run.
    static func note(_ finding: String) {
        guard noted.insert(finding).inserted else { return }
        log.notice("glass: \(finding, privacy: .public)")
    }

    /// The integer a private key of the glass holds; nil when the view has no integer getter for it.
    static func integer(_ key: String, of view: NSGlassEffectView) -> Int? {
        guard let method = class_getInstanceMethod(type(of: view), NSSelectorFromString(key)),
            let type = method_copyReturnType(method) as UnsafeMutablePointer<CChar>?
        else { return nil }
        defer { free(type) }
        guard integerTypes.contains(String(cString: type)) else { return nil }
        return (view.value(forKey: key) as? NSNumber)?.intValue
    }

    /// Sets a private integer key of the glass. False when the view has no setter for it that takes an integer.
    @discardableResult
    static func set(_ value: Int, _ key: String, on view: NSGlassEffectView) -> Bool {
        guard let method = class_getInstanceMethod(type(of: view), NSSelectorFromString("set\(key):")),
            method_getNumberOfArguments(method) == 3,
            let type = method_copyArgumentType(method, 2) as UnsafeMutablePointer<CChar>?
        else { return false }
        defer { free(type) }
        guard integerTypes.contains(String(cString: type)) else { return false }
        view.setValue(value, forKey: key)
        return true
    }

    private static let integerTypes: Set<String> = ["q", "Q", "l", "L", "i", "I"]

    /// The backdrop filter's blur: one even radius over the whole glass, and five extra layers of blur that come in
    /// with different strength in different parts of it (the system's are all on, over a radius of 5, which is what
    /// turns the desktop under the glass to milk). With the layers off the radius alone blurs the desktop evenly:
    /// 12 turns what is behind into soft colour, while the bend at the rim still carries it. (2.5 left it nearly
    /// sharp; at 6 the author still found too much of what was behind showing, 2026-12-14.)
    private static let sharpBackdrop: [(key: String, value: Double)] =
        [("inputBlurRadius", 12)] + (0...4).map { ("inputBlurOpacity\($0)", 0.0) }

    /// Draws the desktop under the glass under that light, even blur: finds the backdrop layers in the glass and the
    /// filter on them that blurs (the one with the blur layers), and sets its blur. A layer is touched only when a
    /// value differs, and its filters are handed back to it so the change shows. False when no such filter was
    /// found.
    /// The backdrop blur as the system drew it, per variant, kept the first time it is changed.
    private static var original: [Int: [String: Double]] = [:]

    static func sharpened(variant: Int) -> Bool { original[variant] != nil }

    /// Sharp: the backdrop under the light, even blur. Not sharp: the blur put back as the system had it for this
    /// variant, when this changed it before; otherwise nothing.
    static func blur(_ view: NSGlassEffectView, sharp: Bool, variant: Int) -> Bool {
        guard let root = view.layer else { return false }
        var found = false
        var layers = [root]
        while let layer = layers.popLast() {
            layers.append(contentsOf: layer.sublayers ?? [])
            guard NSStringFromClass(type(of: layer)) == "CABackdropLayer", let filters = layer.filters else { continue }
            var changed = false
            for case let filter as NSObject in filters {
                let inputs = NSSelectorFromString("inputKeys")
                guard filter.responds(to: inputs),
                    let keys = filter.perform(inputs)?.takeUnretainedValue() as? [String],
                    keys.contains("inputBlurOpacity0")
                else { continue }
                found = true
                for (key, value) in sharpBackdrop where keys.contains(key) {
                    let now = (filter.value(forKey: key) as? NSNumber)?.doubleValue
                    if sharp, let now, original[variant]?[key] == nil { original[variant, default: [:]][key] = now }
                    guard let aim = sharp ? value : original[variant]?[key], now != aim else { continue }
                    filter.setValue(aim, forKey: key)
                    changed = true
                }
            }
            if changed {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.filters = filters
                CATransaction.commit()
            }
        }
        return found
    }
}

// MARK: - Panel

/// Glass in a window that is not key draws dull and grey, flat and without its gloss. The HUD never takes key
/// status (it would take the keys being typed), and Kenar is never the active app, so the panel only reports itself
/// as key, and as having the key and active look, to whatever draws in it. The last three are private AppKit
/// methods: overridden here they are simply never called on a macOS that no longer has them.
private final class HUDPanel: NSPanel {
    override var isKeyWindow: Bool { true }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    @objc func _hasKeyAppearance() -> Bool { true }
    @objc func _hasActiveAppearance() -> Bool { true }
    @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
}

/// The panel's content: the system glass in the island's outline, and the drawing over it. The panel is as large
/// as the island can ever get, with room around it for the bloom and for the glass's own shadow.
///
/// The glass is an `NSGlassEffectView` exactly the island's size, with the island's corners. No view around it cuts
/// it, nothing opaque lies over it, and nothing of ours lies just outside its edge, where its lens gathers the
/// desktop it bends in at the rim (a shadow of our own there would be bent in as a dark band). Its black is its own
/// tint. What it is made of follows the setting (`GlassLook`): the Dock's private variant over a lightly blurred
/// backdrop, which bends the desktop at the edge the most; the loupe; or the public clear style. A display link
/// reads the springs once a frame; it sleeps while nothing moves.
private final class HUDStage: NSView {
    /// Called when the HUD has gone out of sight.
    var onGone: (@MainActor () -> Void)?

    private let model: HUDModel
    private let glass = NSGlassEffectView()
    private let drawing: NSHostingView<HUDView>
    private var link: CADisplayLink?
    /// The outline the glass was last fitted to.
    private var fitted: IslandOutline?
    /// The glass as made: the look asked for, or the public clear glass where the private keys are missing.
    private var recipe = GlassRecipe.of(.clear)
    /// The variant the public clear style sets, read before anything private is touched; the clear look goes back
    /// to it. Nil where the view has no such key.
    private var publicVariant: Int?
    /// Frames in a row on which the glass had to be taken out of its subdued state. Should AppKit put it back
    /// every time, the glass is left as AppKit has it rather than fought over on every frame.
    private var subdueStreak = 0
    /// Frames shown without the backdrop filter found: the first few can come before the glass has built it.
    private var sharpMisses = 0

    init(model: HUDModel, look: GlassLook) {
        self.model = model
        drawing = NSHostingView(rootView: HUDView(model: model))
        super.init(frame: CGRect(origin: .zero, size: HUDMetrics.panel))
        wantsLayer = true

        // Made whole before it joins a window: a glass changed while it lays itself out has crashed SwiftUI.
        glass.style = .clear
        publicVariant = GlassTuning.integer("_variant", of: glass)
        glass.cornerRadius = HUDMetrics.cornerRadius
        // Always the dark glass, whatever the system appearance.
        glass.appearance = NSAppearance(named: .darkAqua)
        glass.contentView = NSView()
        use(look)
        addSubview(glass)
        drawing.sizingOptions = []
        drawing.safeAreaRegions = []
        drawing.frame = bounds
        addSubview(drawing)
        refreshSurface()
        fit()
    }

    required init?(coder: NSCoder) { nil }

    /// Makes the glass the look asked for, in place and with no animation. A private variant the view does not
    /// answer leaves the public clear glass, logged once.
    func use(_ look: GlassLook) {
        var made = GlassRecipe.of(look)
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.allowsImplicitAnimation = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let variant = made.variant,
            GlassTuning.integer("_variant", of: glass) == nil || !GlassTuning.set(variant, "_variant", on: glass)
        {
            GlassTuning.note("no private variant on this macOS: the public clear glass")
            made = .of(.clear)
        }
        if made.variant == nil, let publicVariant { GlassTuning.set(publicVariant, "_variant", on: glass) }
        glass.tintColor = NSColor.black.withAlphaComponent(made.tint)
        CATransaction.commit()
        NSAnimationContext.endGrouping()
        recipe = made
        if model.recipe != made { model.recipe = made }
        let variant = GlassTuning.integer("_variant", of: glass).map(String.init) ?? "none"
        GlassTuning.note("look \(look.rawValue): variant \(variant), tint \(made.tint), sharp backdrop \(made.sharp)")
        tune()
    }

    /// Keeps the glass as made. AppKit rebuilds the glass's insides now and then (a new size, a change of key
    /// state), which puts the backdrop's blur back and can drop the variant, so this runs on every frame and every
    /// tick while the HUD is up. It walks a handful of layers and changes nothing that is already right.
    private func tune() {
        guard !glass.isHidden else { return }
        let current = GlassTuning.integer("_variant", of: glass)
        if let variant = recipe.variant ?? publicVariant, let current, current != variant {
            GlassTuning.set(variant, "_variant", on: glass)
        }
        // The glass of an inactive window is subdued: flat and grey.
        if subdueStreak <= 10, let subdued = GlassTuning.integer("_subduedState", of: glass) {
            if subdued == 0 {
                subdueStreak = 0
            } else {
                subdueStreak += 1
                GlassTuning.set(0, "_subduedState", on: glass)
                GlassTuning.note("the glass was subdued (\(subdued)); set back to 0")
                if subdueStreak > 10 { GlassTuning.note("AppKit keeps the glass subdued; left as it is") }
            }
        }
        // Dock and the public clear glass are one variant, so going from Dock to Clear rebuilds nothing: the blur
        // this sharpened is put back as the system had it.
        if !recipe.sharp, let current, glass.window?.isVisible == true, GlassTuning.sharpened(variant: current) {
            _ = GlassTuning.blur(glass, sharp: false, variant: current)
        }
        if recipe.sharp, glass.window?.isVisible == true {
            if GlassTuning.blur(glass, sharp: true, variant: current ?? -1) {
                sharpMisses = 0
                GlassTuning.note("backdrop blur filter found and kept at a light, even blur")
            } else {
                sharpMisses += 1
                if sharpMisses > 30 {
                    GlassTuning.note("no backdrop blur filter found: the backdrop stays as the variant draws it")
                }
            }
        }
    }

    /// Reduce Transparency: the drawing paints an opaque plate and the glass steps aside.
    func refreshSurface() {
        let hidden = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        if glass.isHidden != hidden { glass.isHidden = hidden }
    }

    /// Moves the window's opacity and the glass to where the model is now. On the way in and out the glass has only
    /// its share of the plate (`HUDEntry.solidity`); the drawing paints the rest, out of focus. The glass's frame is
    /// touched only when the outline has changed, which a slide inside the normal range or a card at rest, a change
    /// of song included, never does.
    /// Returns true when the glass changed shape or solidity this frame.
    @discardableResult func fit() -> Bool {
        let frame = model.frame
        let island = model.island
        let opacity = HUDEntry.opacity(frame.presence) * island.dip
        if let window, abs(window.alphaValue - opacity) > 0.0005 { window.alphaValue = opacity }
        // Reduce Motion: the way in and out is opacity alone, the window's.
        let solidity = model.calm ? 1 : HUDEntry.solidity(frame.presence)
        let outline = island.outline
        guard outline != fitted || abs(glass.alphaValue - solidity) > 0.0005 else { return false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if abs(glass.alphaValue - solidity) > 0.0005 { glass.alphaValue = solidity }
        if outline != fitted {
            fitted = outline
            glass.frame = flipped(outline.rect)
            if glass.cornerRadius != outline.radius { glass.cornerRadius = outline.radius }
        }
        CATransaction.commit()
        return true
    }

    /// A rectangle in the drawing's coordinates (top left origin) in the view's own.
    private func flipped(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Starts the frame clock; it stops itself once every spring has come to rest.
    func run() {
        if link == nil {
            link = displayLink(target: self, selector: #selector(step(_:)))
            link?.add(to: .main, forMode: .common)
        }
        link?.isPaused = false
    }

    func rest() {
        link?.isPaused = true
    }

    /// Frames until the glass settings are checked again while its shape holds still.
    private var tuneCountdown = 0

    /// Ends the frame clock for good. The link holds the stage, so a stage that is to go has to end it first.
    func stop() {
        link?.invalidate()
        link = nil
    }

    /// One drawing now, with the frame clock asleep: the song's progress moving while nothing else does.
    func tick() {
        guard link?.isPaused ?? true else { return }
        model.clock = max(model.clock, CACurrentMediaTime())
        tune()
    }

    @objc private func step(_ link: CADisplayLink) {
        // Never back: a state that came just now may already have been drawn a frame ahead.
        let time = max(link.targetTimestamp, model.clock)
        model.clock = time
        // The glass's private settings walk its layer tree: redone whenever its shape changes (AppKit may rebuild
        // them then), otherwise a few times a second, not on every frame of a slide.
        if fit() || tuneCountdown <= 0 {
            tune()
            tuneCountdown = 15
        } else {
            tuneCountdown -= 1
        }
        if model.motion.isGone(at: time) {
            link.isPaused = true
            onGone?()
        } else if model.isSettled(at: time) {
            link.isPaused = true
        }
    }
}

/// Shows the island on the screen under the pointer, in the middle or above the Dock: the level while a slide or a
/// key changes it, and the song card when the song changes. The panel takes no clicks and no focus, joins every
/// Space and full-screen app, and is ordered out while hidden.
///
/// One island, never two plates. A slide takes it at once, from a card too; a finger only resting on an edge does
/// not take it from a card. A card that arrives during a slide waits for the slide to end, and a card a slide
/// interrupted comes back after it for the rest of its time, if enough is left; its time only runs while it is on
/// show.
@MainActor final class HUDController {
    var enabled = true {
        didSet {
            guard enabled else {
                speechTask?.cancel()
                speechTask = nil
                // The level goes. A song card on show stays: it has a setting of its own.
                levelUp = false
                guard model.face == .card, up else { return retire() }
                hideTask?.cancel()
                hideTask = nil
                return
            }
            // Built when the app turns the HUD on, so the first touch does not wait for the panel.
            if panel == nil { makePanel().contentView?.layoutSubtreeIfNeeded() }
        }
    }
    /// Seconds the HUD stays after the finger lifts.
    var hideDelay: Double = 1.2
    /// What the plate's glass is made of. A HUD that is up changes at once.
    var glass: GlassLook = .dock {
        didSet {
            guard glass != oldValue else { return }
            stage?.use(glass)
        }
    }
    var position: HUDPosition = .centre {
        didSet {
            // A HUD that is up moves at once: the settings page previews the place it has just set.
            guard position != oldValue, up, let panel, let screen = panel.screen else { return }
            panel.setFrame(Self.frame(on: screen, position: position), display: true)
        }
    }

    private let model = HUDModel()
    private var panel: HUDPanel?
    private var stage: HUDStage?
    /// The panel is on screen, on its way in or out or neither.
    private var up = false
    /// Counts shows, so a hide that was overtaken by a show does nothing.
    private var generation = 0
    private var hideTask: Task<Void, Never>?
    private var nitsTask: Task<Void, Never>?
    private var speechTask: Task<Void, Never>?
    private var lastState = Date.distantPast
    private var lastSpeech = Date.distantPast
    private var lastSpoken = ""

    /// A level state is on show, or lingering before its hide.
    private var levelUp = false
    /// The latest song card: on show, waiting for a slide to end, or done.
    private var card: TrackCard?
    /// Seconds of on-show time the card has left, as of `cardSince`; and when it went on show (nil while not).
    private var cardLeft: TimeInterval = 0
    private var cardSince: TimeInterval?
    private var cardArrived: TimeInterval = 0
    private var cardTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    /// A new Space or a change of screens can bring a replacement dock or take it away, and the accessibility
    /// display options can change while the HUD is up; all are watched.
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []

    init() {
        // A replacement dock hidden at the first show would put the plate on it once: its place is learnt before.
        Self.learnBottomBars()
        let workspace = NSWorkspace.shared.notificationCenter
        let spaces = workspace.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { HUDController.learnBottomBars(again: true) } }
        let screens = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { HUDController.learnBottomBars(again: true) } }
        // Reduce Transparency and Reduce Motion, turned on or off while the HUD is up.
        let display = workspace.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stage?.refreshSurface()
                self?.readCalm()
            }
        }
        observers = [(workspace, spaces), (NotificationCenter.default, screens), (workspace, display)]
    }

    isolated deinit {
        hideTask?.cancel()
        nitsTask?.cancel()
        speechTask?.cancel()
        cardTask?.cancel()
        tickTask?.cancel()
        for observer in observers { observer.center.removeObserver(observer.token) }
        stage?.stop()
    }

    func handle(_ update: HUDUpdate) {
        switch update {
        case .show(let state): show(state)
        case .hide(let immediately): hide(immediately: immediately)
        }
    }

    /// Shows a sample for the settings page.
    func preview(_ action: EdgeAction, level: Double) {
        var state = HUDState(action: action, level: level)
        // Brightness previews the display as it is: a sample level beside the real reading would contradict it.
        if action == .brightness, let display = Brightness.builtInDisplay(), let now = Brightness.get(display) {
            state.level = now
            state.nits = Brightness.whiteNits()
        }
        handle(.show(state))
        handle(.hide(immediately: false))
    }

    private func show(_ state: HUDState) {
        guard enabled, state.action != .off else { return }
        let now = CACurrentMediaTime()
        // A finger resting on an edge does not take the island from a song card; the slide that follows does.
        let onCard = up && model.face == .card
        if onCard, state.phase == .peek, cardSince != nil { return }
        generation += 1
        hideTask?.cancel()
        hideTask = nil
        if onCard { pauseCard(at: now) }
        levelUp = true
        // Only a HUD already up for the same control moves to the new state; any other shows it at once.
        let continuing =
            up && model.face == .level && model.state.action == state.action
            && model.state.available == state.available
        readCalm()
        model.show(state, animated: continuing, time: now)
        if model.face != .level { model.turn(to: .level, animated: up, time: now) }
        // A state that is not animated is drawn in this turn; one that is waits for the next frame. The frame
        // clock runs a frame ahead of now, so the clock is moved on from wherever it stands: the drawing follows
        // the clock, and a clock left as it was would leave the old state up under the new outline.
        if !continuing { model.clock = max(model.clock.nextUp, now) }
        lastState = Date()
        // With no screen to stand on there is no HUD to follow or to speak for.
        guard present(at: now, moved: !continuing) else { return }
        followNits()
        announce()
    }

    /// Reduce Motion as it is set now; it can change while the HUD is up.
    private func readCalm() {
        let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if model.calm != calm { model.calm = calm }
    }

    /// Puts the panel on screen and brings the HUD into focus: opacity and blur from one spring, which the stage
    /// reads every frame. A HUD on its way out turns back from where it had got to. `moved`: the clock was
    /// moved on for a state that is not animated. False when there is no screen to put it on.
    private func present(at now: TimeInterval, moved: Bool) -> Bool {
        let panel = self.panel ?? makePanel()
        let arriving = !up
        stage?.refreshSurface()
        if arriving {
            let pointer = NSEvent.mouseLocation
            guard
                let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? NSScreen.main
            else { return false }
            panel.setFrame(Self.frame(on: screen, position: position), display: false)
            panel.alphaValue = 0
            up = true
            panel.orderFrontRegardless()
        }
        model.appear(time: now)
        // A panel just put up is drawn here one frame into its way in, so it never waits fully transparent for
        // the frame clock: the clock only has to carry on.
        if arriving { model.clock = max(model.clock, now + HUDMetrics.firstFrame) }
        // A state that is not animated changes the outline at once; the glass follows in the same turn. Anything
        // else is the next frame's.
        if arriving || moved { stage?.fit() }
        stage?.run()
        return true
    }

    private func hide(immediately: Bool) {
        // Only a level on show has anything to hide: a card holds the island on its own time.
        guard up, levelUp else { return }
        let peeked = model.state.phase == .peek
        let linger = immediately ? 0 : peeked ? min(hideDelay, HUDMetrics.peekLinger) : hideDelay
        // A pull lasts only while states keep coming. One left standing when the touch is over (a key pressed at
        // the wall, a slide that ended mid-pull) holds for a moment and springs back.
        let strained = !immediately && model.state.stretch > 0 && model.state.boost == nil
        let generation = self.generation
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            if strained {
                try? await Task.sleep(for: .seconds(HUDMetrics.nudgeHold))
                guard let self, !Task.isCancelled, generation == self.generation else { return }
                self.model.relax()
                self.stage?.run()
            }
            if linger > 0 { try? await Task.sleep(for: .seconds(linger)) }
            guard let self, !Task.isCancelled, generation == self.generation else { return }
            self.levelUp = false
            self.nitsTask?.cancel()
            self.nitsTask = nil
            // A card that waited for the slide, or that the slide interrupted, has the island back.
            if self.resumeCard() { return }
            // Out of focus and away. The stage reports when nothing is left to see, and the panel retires then.
            self.readCalm()
            self.model.leave(quickly: immediately)
            self.stage?.run()
            // Should the frame clock not run (a display gone to sleep), the panel goes all the same, so the next
            // touch finds it down and puts it up where the pointer is.
            let way = immediately ? HUDSprings.leaveNow : HUDSprings.leave
            try? await Task.sleep(for: .seconds(way.settlingDuration + 0.1))
            guard !Task.isCancelled, generation == self.generation else { return }
            self.retire()
        }
    }

    private func retire() {
        hideTask?.cancel()
        hideTask = nil
        nitsTask?.cancel()
        nitsTask = nil
        pauseCard(at: CACurrentMediaTime())
        levelUp = false
        guard up else { return }
        up = false
        model.vanish()
        stage?.rest()
        panel?.alphaValue = 0
        panel?.orderOut(nil)
    }

    // MARK: Place

    /// The panel's frame with the plate, at its normal size, centred on the screen, or bottom centre above whatever
    /// runs along the bottom edge. What the plate gains past the top of a range, it gains to the right.
    static func frame(on screen: NSScreen, position: HUDPosition) -> CGRect {
        let plate = HUDMetrics.plate
        let bottom: CGFloat
        switch position {
        case .centre: bottom = screen.frame.midY - plate.height / 2
        case .bottom:
            bottom = screen.frame.minY + max(bottomBar(on: screen) + HUDMetrics.dockGap, HUDMetrics.bottomInset)
        }
        return CGRect(
            x: (screen.frame.midX - plate.width / 2).rounded() - HUDMetrics.margin - HUDMetrics.levelInset,
            y: bottom.rounded() - HUDMetrics.margin, width: HUDMetrics.panel.width, height: HUDMetrics.panel.height)
    }

    /// How far up from the bottom of the screen the system Dock or another app's bar reaches. The system counts only
    /// its own Dock in `visibleFrame`; a replacement dock is found as a window above the normal level that sits on
    /// the bottom edge, at least a third of the screen wide and under 40 % of its height.
    static func bottomBar(on screen: NSScreen) -> CGFloat {
        let display = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
        let systemTop = screen.visibleFrame.minY - screen.frame.minY
        let found = visibleBottomBar(on: screen)
        if let found {
            seenBars[display] = found
            return max(systemTop, found.height)
        }
        // A replacement dock hides over full-screen video and comes back when the pointer reaches the bottom: while
        // its app runs, its place stays kept, or it would come up under the plate.
        if let seen = seenBars[display] {
            // Still running: the process answers a null signal (or refuses it, which it can only do alive).
            if kill(seen.owner, 0) == 0 || errno == EPERM { return max(systemTop, seen.height) }
            seenBars[display] = nil
        }
        return systemTop
    }

    /// Looks along the bottom of every screen, so `bottomBar` knows a replacement dock's place before the first
    /// show: run when the controller is made and when the Space or the screens change. A bar that comes back with
    /// the change is caught by a second look a moment later.
    static func learnBottomBars(again: Bool = false) {
        for screen in NSScreen.screens { _ = bottomBar(on: screen) }
        guard again else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.6))
            for screen in NSScreen.screens { _ = bottomBar(on: screen) }
        }
    }

    /// Bars seen along each display's bottom edge, and the process that owns each.
    private static var seenBars: [CGDirectDisplayID: (height: CGFloat, owner: pid_t)] = [:]

    private static func visibleBottomBar(on screen: NSScreen) -> (height: CGFloat, owner: pid_t)? {
        var best: (height: CGFloat, owner: pid_t)?
        guard let mainTop = NSScreen.screens.first?.frame.maxY,
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
        else { return nil }
        let own = ProcessInfo.processInfo.processIdentifier
        for window in windows {
            guard let owner = window[kCGWindowOwnerPID as String] as? Int32, owner != own,
                (window[kCGWindowLayer as String] as? Int) ?? 0 > 0,
                (window[kCGWindowAlpha as String] as? Double) ?? 1 > 0,
                let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                let rect = CGRect(dictionaryRepresentation: bounds)
            else { continue }
            // Window bounds have their origin at the top left of the main display.
            let frame = CGRect(x: rect.minX, y: mainTop - rect.maxY, width: rect.width, height: rect.height)
            guard abs(frame.minY - screen.frame.minY) < 4, frame.width >= screen.frame.width / 3,
                frame.height < screen.frame.height * 0.4, screen.frame.intersects(frame)
            else { continue }
            let height = frame.maxY - screen.frame.minY
            if height > best?.height ?? 0 { best = (height, owner) }
        }
        return best
    }

    // MARK: Nits

    /// The reading a state carries is from the moment it was sent, and the panel glides for a moment after a key
    /// press. While a brightness HUD is up and no slide is streaming states, the panel is read again 15 times a
    /// second. The boost reports its own aim, which the panel's reading would contradict.
    private func followNits() {
        let state = model.state
        guard state.action == .brightness, state.available, state.boost == nil, state.nits != nil else {
            nitsTask?.cancel()
            nitsTask = nil
            return
        }
        guard nitsTask == nil else { return }
        nitsTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(66))
                guard let self, !Task.isCancelled else { return }
                guard self.up, Date().timeIntervalSince(self.lastState) > 0.1 else { continue }
                // A number that changed here is news for VoiceOver as much as one a state brought.
                guard let nits = Brightness.whiteNits(), self.model.refresh(nits: nits) else { continue }
                // Nothing is moving, so the frame clock is asleep: one frame of it draws the new number.
                self.stage?.run()
                self.announce()
            }
        }
    }

    // MARK: VoiceOver

    /// VoiceOver hears the level at most every 0.6 s while it changes, and always the value it came to rest on.
    /// A resting finger is spoken only once it has stayed a moment, and a brightness reading once the panel has
    /// caught up with the key, so neither a brush of the edge nor a stale number is read out.
    private func announce() {
        guard NSWorkspace.shared.isVoiceOverEnabled, speechTask == nil else { return }
        let state = model.state
        let settle = state.phase == .peek ? 0.4 : state.action == .brightness && state.boost == nil ? 0.35 : 0
        let wait = max(0.6 - Date().timeIntervalSince(lastSpeech), settle)
        guard wait > 0 else { return speak() }
        speechTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled else { return }
            self.speechTask = nil
            self.speak()
        }
    }

    private func speak() {
        // A touch that left without changing anything is not worth a word.
        if model.state.phase == .peek, hideTask != nil || !up { return }
        let text = HUDReadout.spoken(for: model.state, nits: model.nits)
        // The same words again within a moment are a repeat (a key held at the end of the range), not news.
        guard text != lastSpoken || Date().timeIntervalSince(lastSpeech) > 1.5 else { return }
        lastSpoken = text
        lastSpeech = Date()
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.low.rawValue])
    }

    // MARK: Window

    private func makePanel() -> HUDPanel {
        let panel = HUDPanel(
            contentRect: CGRect(origin: .zero, size: HUDMetrics.panel), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The window's own shadow would be cut from the whole panel; the glass casts its own around the island.
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.isExcludedFromWindowsMenu = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let stage = HUDStage(model: model, look: glass)
        stage.onGone = { [weak self] in self?.retire() }
        panel.contentView = stage
        self.stage = stage
        self.panel = panel
        return panel
    }
}

// MARK: - Song card

extension HUDController {
    /// Shows the song card: Spotify's song changed, or a bottom-edge tap or flick was sent. The same card comes a
    /// second time, same id and moment, once its cover has loaded.
    func showCard(_ card: TrackCard) {
        let now = CACurrentMediaTime()
        let age = max(0, Date().timeIntervalSince(card.stamp))
        let visible = up && model.face == .card
        // The same card again with its cover: the cover comes in where the card is, and stays a moment. A card no
        // longer on show is only kept up to date, never brought back for its cover.
        if let kept = self.card, kept.id == card.id, kept.stamp == card.stamp {
            self.card = card
            guard visible, cardSince != nil else { return }
            readCalm()
            model.receive(card, replacing: true, time: now, age: age)
            if remaining(at: now) < CardMetrics.coverHold {
                pauseCard(at: now)
                cardLeft = CardMetrics.coverHold
                startCard(at: now)
            } else {
                tickIfPlaying()
            }
            stage?.run()
            return
        }
        self.card = card
        cardArrived = now
        cardLeft = CardMetrics.hold(for: card.reason)
        cardSince = nil
        cardTask?.cancel()
        cardTask = nil
        // A slide still under the finger has the island: the card waits for it to end. A level only lingering
        // after the finger lifted gives way at once.
        if up, model.face == .level, levelUp, hideTask == nil, model.state.phase == .adjusting { return }
        generation += 1
        hideTask?.cancel()
        hideTask = nil
        nitsTask?.cancel()
        nitsTask = nil
        levelUp = false
        readCalm()
        model.receive(card, replacing: visible, time: now, age: age)
        model.turn(to: .card, animated: up, time: now)
        guard present(at: now, moved: false) else { return }
        startCard(at: now)
        announce(card)
    }

    /// The top-edge seek: the card of the song on show follows the finger in place, its times and progress line at
    /// the finger's position, and stays up while the finger moves. The first call brings the card up.
    func showScrub(_ card: TrackCard) {
        let now = CACurrentMediaTime()
        guard up, model.face == .card, let kept = self.card, kept.id == card.id, cardSince != nil else {
            showCard(card)
            return
        }
        self.card = card
        readCalm()
        model.receive(card, replacing: true, time: now, age: 0)
        // A full hold from the latest move; the end is rescheduled only when it has come noticeably closer.
        let hold = CardMetrics.hold(for: card.reason)
        if remaining(at: now) < hold - 0.5 {
            pauseCard(at: now)
            cardLeft = hold
            startCard(at: now)
        }
        stage?.run()
    }

    /// The card goes on show: its time starts running, and so does its progress if the song plays.
    private func startCard(at now: TimeInterval) {
        cardSince = now
        scheduleCardEnd()
        tickIfPlaying()
    }

    /// Seconds of on-show time the card has left.
    private func remaining(at now: TimeInterval) -> TimeInterval {
        guard let since = cardSince else { return cardLeft }
        return cardLeft - (now - since)
    }

    /// The card's time stops: a slide took the island, or the card is done.
    private func pauseCard(at now: TimeInterval) {
        cardTask?.cancel()
        cardTask = nil
        tickTask?.cancel()
        tickTask = nil
        guard let since = cardSince else { return }
        cardLeft = max(0, cardLeft - (now - since))
        cardSince = nil
    }

    private func scheduleCardEnd() {
        cardTask?.cancel()
        let generation = self.generation
        let wait = max(remaining(at: CACurrentMediaTime()), 0)
        cardTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled, generation == self.generation else { return }
            self.endCard()
        }
    }

    /// Out of focus and away, as the level goes.
    private func endCard() {
        let now = CACurrentMediaTime()
        pauseCard(at: now)
        cardLeft = 0
        readCalm()
        // The content goes first and the plate a moment after it; under Reduce Motion they go together.
        let after = model.calm ? 0 : CardMetrics.plateAfter
        model.fadeCard(time: now)
        model.leave(quickly: false, time: now + after)
        stage?.run()
        // Should the frame clock not run, the panel goes all the same.
        let generation = self.generation
        cardTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(HUDSprings.leave.settlingDuration + after + 0.1))
            guard let self, !Task.isCancelled, generation == self.generation else { return }
            self.retire()
        }
    }

    /// The level is leaving: a card that waited for it, or that it interrupted, takes the island back for the rest
    /// of its time, if enough is left and it is still fresh. True when it did.
    private func resumeCard() -> Bool {
        let now = CACurrentMediaTime()
        guard up, let card, cardSince == nil, cardLeft >= CardMetrics.returnAtLeast,
            now - cardArrived < CardMetrics.staleAfter
        else { return false }
        readCalm()
        model.receive(card, replacing: false, time: now, age: max(0, Date().timeIntervalSince(card.stamp)))
        model.turn(to: .card, animated: true, time: now)
        model.appear(time: now)
        startCard(at: now)
        stage?.run()
        return true
    }

    /// While a playing card is on show, a drawing a few times a second moves its progress, with the frame clock
    /// asleep.
    private func tickIfPlaying() {
        tickTask?.cancel()
        tickTask = nil
        guard let card, card.playing, card.duration != nil, card.position != nil else { return }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(CardMetrics.tick))
                guard let self, !Task.isCancelled else { return }
                self.stage?.tick()
            }
        }
    }

    /// VoiceOver hears the song once, as the card comes up.
    private func announce(_ card: TrackCard) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        let text =
            switch card.reason {
            case .paused: "Paused, \(card.title)"
            case .resumed: "Playing, \(card.title)"
            case .changed, .next, .previous: card.artist.isEmpty ? card.title : "\(card.title), \(card.artist)"
            }
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
}

// MARK: - Samples

/// The states `Kenar --snapshot` renders, each over a backdrop that is half dark and half a light page, since the
/// island has to read on both. Off screen the glass is a flat fill of its tint, its shadow is painted, and the
/// window's opacity and the glass's share of the plate are the view's: a sample shows the drawing, not what real
/// glass does under it (it bends and blurs nothing here).
@MainActor enum HUDSamples {
    struct Sample {
        var name: String
        var size: CGSize
        var view: AnyView
    }

    /// What happened to the island before the moment drawn; the moment is 0 for a still, a strip's frame times
    /// after it. The model's clock is already at the moment drawn, so a script can leave out what happens later.
    private typealias Script = (HUDModel) -> Void

    static let canvas = HUDMetrics.panel

    static var all: [Sample] {
        let stills =
            levelStills.map { still in
                (name: still.name, solid: still.solid, calm: false, script: level(still.state))
            } + glassStills + cardStills
        let strips = levelStrips + cardStrips
        return stills.map { still in
            Sample(
                name: still.name, size: canvas,
                view: AnyView(scene(at: 0, solid: still.solid, calm: still.calm, still.script)))
        }
            + strips.map { strip in
                Sample(
                    name: strip.name,
                    size: CGSize(width: canvas.width, height: canvas.height * CGFloat(strip.times.count)),
                    view: AnyView(
                        VStack(spacing: 0) {
                            ForEach(strip.times, id: \.self) { time in
                                scene(at: time, calm: strip.calm, strip.script)
                                    .overlay(alignment: .topLeading) {
                                        Text("\(Int((time * 1000).rounded())) ms")
                                            .font(.system(size: 9, weight: .medium).monospacedDigit())
                                            .foregroundStyle(.white.opacity(0.7))
                                            .padding(6)
                                    }
                            }
                        }))
            }
    }

    // MARK: Level

    private static let levelStills: [(name: String, state: HUDState, solid: Bool)] = [
        ("volume-15", HUDState(action: .volume, level: 0.15), false),
        ("volume-65", HUDState(action: .volume, level: 0.65), false),
        ("volume-full", HUDState(action: .volume, level: 1), false),
        ("volume-peek", HUDState(action: .volume, level: 0.65, phase: .peek), false),
        ("volume-muted", HUDState(action: .volume, level: 0.4, muted: true), false),
        ("volume-zero", HUDState(action: .volume, level: 0, muted: true), false),
        ("volume-stretch", HUDState(action: .volume, level: 1, stretch: 0.8), false),
        ("volume-cap", HUDState(action: .volume, level: 0.45, cap: 0.7), false),
        ("volume-cap-stretch", HUDState(action: .volume, level: 0.7, stretch: 0.4, cap: 0.7), false),
        ("volume-fixed", HUDState(action: .volume, level: 0, available: false), false),
        ("volume-65-solid", HUDState(action: .volume, level: 0.65), true),
        ("brightness-low", HUDState(action: .brightness, level: 0.06, nits: 10), false),
        ("brightness-380", HUDState(action: .brightness, level: 0.72, nits: 380), false),
        ("brightness-600", HUDState(action: .brightness, level: 1, nits: 600), false),
        ("brightness-boost-off", HUDState(action: .brightness, level: 1, nits: 600, stretch: 0.3, note: "Battery low"), false),
        ("brightness-peek", HUDState(action: .brightness, level: 0.72, phase: .peek, nits: 380), false),
        ("brightness-percent", HUDState(action: .brightness, level: 0.8), false),
        ("brightness-stretch", HUDState(action: .brightness, level: 1, nits: 600, stretch: 0.6), false),
        ("brightness-boost-start", HUDState(action: .brightness, level: 1, nits: 850, boost: 0.25), false),
        ("brightness-boost", HUDState(action: .brightness, level: 1, nits: 1150, boost: 0.5), false),
        ("brightness-peak", HUDState(action: .brightness, level: 1, nits: 1600, boost: 1), false),
        (
            "brightness-limited",
            HUDState(action: .brightness, level: 1, nits: 1300, boost: 0.62, ceiling: 1104), false
        ),
        ("brightness-none", HUDState(action: .brightness, level: 0, available: false), false),
    ]

    /// The first frame a panel shows is one frame into its way in (`HUDMetrics.firstFrame`).
    private static let enterTimes = [0.008, 0.017, 0.033, 0.05, 0.067, 0.083, 0.1, 0.12, 0.15, 0.25]
    private static let leaveTimes = [0, 0.05, 0.1, 0.15, 0.2, 0.25, 0.32, 0.4]

    private static var levelStrips: [(name: String, calm: Bool, times: [Double], script: Script)] {
        [
            ("motion-enter", false, enterTimes, level(HUDState(action: .volume, level: 0.65), entering: true)),
            (
                "motion-enter-peek", false, enterTimes,
                level(HUDState(action: .brightness, level: 0.72, phase: .peek, nits: 380), entering: true)
            ),
            (
                "motion-leave", false, leaveTimes,
                { model in
                    level(HUDState(action: .volume, level: 0.65))(model)
                    model.leave(quickly: false, time: 0)
                }
            ),
            (
                "motion-wake", false, [0, 0.03, 0.06, 0.1, 0.16, 0.26, 0.5],
                level(HUDState(action: .volume, level: 0.65), from: HUDState(action: .volume, level: 0.6, phase: .peek))
            ),
            (
                "motion-snap", false, [0, 0.03, 0.06, 0.1, 0.16, 0.26, 0.5],
                level(
                    HUDState(action: .brightness, level: 1, nits: 850, boost: 0.25),
                    from: HUDState(action: .brightness, level: 1, nits: 600, stretch: 1))
            ),
            (
                "motion-release", false, [0, 0.04, 0.08, 0.14, 0.22, 0.34, 0.6],
                level(HUDState(action: .volume, level: 1), from: HUDState(action: .volume, level: 1, stretch: 0.9))
            ),
        ]
    }

    /// The level on show: long since in view, or coming in at the moment drawn; moved from another state at it.
    private static func level(_ state: HUDState, from: HUDState? = nil, entering: Bool = false) -> Script {
        { model in
            model.show(from ?? state, animated: false, time: 0)
            model.appear(time: entering ? 0 : -10)
            if from != nil { model.show(state, animated: true, time: 0) }
        }
    }

    // MARK: Glass

    /// Each look of the glass with the same two states. Off screen only its tint and scrim differ.
    private static var glassStills: [(name: String, solid: Bool, calm: Bool, script: Script)] {
        GlassLook.allCases.flatMap { look in
            [
                ("volume-65", HUDState(action: .volume, level: 0.65)),
                ("brightness-boost", HUDState(action: .brightness, level: 1, nits: 1150, boost: 0.5)),
            ].map { sample in
                (
                    name: "glass-\(look.rawValue)-\(sample.0)", solid: false, calm: false,
                    script: { (model: HUDModel) in
                        model.recipe = .of(look)
                        level(sample.1)(model)
                    } as Script
                )
            }
        }
    }

    // MARK: Card

    private static var cardStills: [(name: String, solid: Bool, calm: Bool, script: Script)] {
        [
            ("card-cover", false, false, card(CardSamples.card(0))),
            ("card-nocover", false, false, card(CardSamples.card(1, cover: false))),
            ("card-long", false, false, card(CardSamples.card(2, position: 251))),
            ("card-paused", false, false, card(CardSamples.card(0, reason: .paused, playing: false))),
            (
                "card-noduration", false, false,
                card({
                    var song = CardSamples.card(1)
                    song.duration = nil
                    song.position = nil
                    return song
                }())
            ),
            ("card-solid", true, false, card(CardSamples.card(0))),
        ]
    }

    private static let cardTimes = [0, 0.05, 0.1, 0.15, 0.2, 0.3, 0.45, 0.7]
    /// A song change, and another one 120 ms into it.
    private static let swapTimes = [0, 0.03, 0.06, 0.1, 0.15, 0.2, 0.3, 0.45, 0.7]
    private static let twiceTimes = [0, 0.06, 0.12, 0.15, 0.18, 0.22, 0.27, 0.35, 0.45, 0.6, 0.85]

    private static var cardStrips: [(name: String, calm: Bool, times: [Double], script: Script)] {
        let volume = HUDState(action: .volume, level: 0.65)
        return [
            // From nothing: the island comes in as a card, out of a blur where it stands; nothing in it travels.
            (
                "card-enter", false, enterTimes,
                { model in
                    model.receive(CardSamples.card(0, reason: .next), replacing: false, time: 0, age: 0)
                    model.turn(to: .card, animated: false, time: 0)
                    model.appear(time: 0)
                }
            ),
            // A change of song on a card that is up: the plate stays still; the old cover and words go the way the
            // finger went and the new ones come in behind them.
            (
                "card-next", false, swapTimes,
                card(CardSamples.card(0), then: CardSamples.card(1, reason: .next, cover: true))
            ),
            (
                "card-previous", false, swapTimes,
                card(CardSamples.card(1), then: CardSamples.card(0, reason: .previous))
            ),
            (
                "card-changed-nocover", false, swapTimes,
                card(CardSamples.card(1), then: CardSamples.card(2, reason: .changed, cover: false))
            ),
            // Two flicks the same way, the second 120 ms into the first, and a flick back.
            (
                "card-next-twice", false, twiceTimes,
                card(
                    CardSamples.card(0), then: CardSamples.card(1, reason: .next),
                    then: CardSamples.card(2, reason: .next), at: 0.12)
            ),
            (
                "card-next-then-previous", false, twiceTimes,
                card(
                    CardSamples.card(0), then: CardSamples.card(1, reason: .next),
                    then: CardSamples.card(0, reason: .previous), at: 0.12)
            ),
            (
                "card-next-calm", true, swapTimes,
                card(CardSamples.card(0), then: CardSamples.card(1, reason: .next))
            ),
            (
                "card-cover-arrives", false, cardTimes,
                card(CardSamples.card(0, cover: false), then: CardSamples.card(0))
            ),
            (
                "card-pause", false, cardTimes,
                card(
                    CardSamples.card(0),
                    then: {
                        var paused = CardSamples.card(0, reason: .paused, playing: false, position: 77)
                        paused.stamp = Date(timeIntervalSinceReferenceDate: 10)
                        return paused
                    }())
            ),
            (
                "card-leave", false, leaveTimes + [0.5, 0.6],
                { model in
                    card(CardSamples.card(0))(model)
                    model.fadeCard(time: 0)
                    model.leave(quickly: false, time: CardMetrics.plateAfter)
                }
            ),
            // The island turning: the level into a card when the song changes, and back when a slide takes it.
            (
                "morph-level-to-card", false, cardTimes,
                { model in
                    level(volume)(model)
                    model.receive(CardSamples.card(1, reason: .next), replacing: false, time: 0, age: 0)
                    model.turn(to: .card, animated: true, time: 0)
                }
            ),
            (
                "morph-card-to-level", false, cardTimes,
                { model in
                    card(CardSamples.card(1))(model)
                    model.show(volume, animated: false, time: 0)
                    model.turn(to: .level, animated: true, time: 0)
                }
            ),
            (
                "morph-boost-to-card", false, cardTimes,
                { model in
                    level(HUDState(action: .brightness, level: 1, nits: 1150, boost: 0.5))(model)
                    model.receive(CardSamples.card(2, reason: .changed), replacing: false, time: 0, age: 0)
                    model.turn(to: .card, animated: true, time: 0)
                }
            ),
            // Reduce Motion: the island fades out, changes shape unseen, and fades back in.
            (
                "morph-calm", true, [0, 0.05, 0.1, 0.15, 0.2, 0.3, 0.45],
                { model in
                    level(volume)(model)
                    model.receive(CardSamples.card(0, reason: .next), replacing: false, time: 0, age: 0)
                    model.turn(to: .card, animated: true, time: 0)
                }
            ),
        ]
    }

    /// A card long since on show, and another arriving at the moment drawn.
    private static func card(_ first: TrackCard, then next: TrackCard? = nil) -> Script {
        { model in
            model.receive(first, replacing: false, time: -10, age: 0)
            model.turn(to: .card, animated: false, time: -10)
            model.appear(time: -10)
            if let next { model.receive(next, replacing: true, time: 0, age: 0) }
        }
    }

    /// As above, and a third song at `moment`, in the middle of the change to the second.
    private static func card(
        _ first: TrackCard, then next: TrackCard, then last: TrackCard, at moment: Double
    ) -> Script {
        { model in
            card(first, then: next)(model)
            if model.clock >= moment { model.receive(last, replacing: true, time: moment, age: 0) }
        }
    }

    // MARK: Drawing

    private static func scene(at time: Double, solid: Bool = false, calm: Bool = false, _ script: Script) -> some View {
        let model = HUDModel()
        model.calm = calm
        model.clock = time
        script(model)
        model.clock = time
        let island = model.island
        let outline = island.outline
        let presence = model.frame.presence
        return ZStack {
            backdrop
            ZStack {
                // The glass's own shadow, around the island and not under it; it comes and goes with the glass.
                Canvas { context, _ in
                    let plate = outline.path
                    var shade = context
                    shade.addFilter(.shadow(color: .black.opacity(0.28), radius: 11, x: 0, y: 4, options: .shadowOnly))
                    shade.fill(plate, with: .color(.black))
                    context.blendMode = .destinationOut
                    context.fill(plate, with: .color(.black))
                }
                .frame(width: HUDMetrics.panel.width, height: HUDMetrics.panel.height)
                .opacity(calm ? 1 : HUDEntry.solidity(presence))
                HUDView(model: model, solid: solid)
            }
            .opacity(HUDEntry.opacity(presence) * island.dip)
        }
        .frame(width: canvas.width, height: canvas.height)
    }

    private static var backdrop: some View {
        HStack(spacing: 0) {
            LinearGradient(
                colors: [Color(red: 0.06, green: 0.07, blue: 0.1), Color(red: 0.21, green: 0.27, blue: 0.42)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            ZStack(alignment: .leading) {
                Color(white: 0.96)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array([148, 182, 126, 190, 160, 104, 178, 140, 186, 120, 170, 150].enumerated()), id: \.offset) {
                        RoundedRectangle(cornerRadius: 1.5).fill(Color(white: 0.22))
                            .frame(width: CGFloat($0.element), height: 3)
                    }
                }
                .padding(.leading, 12)
            }
        }
    }
}
