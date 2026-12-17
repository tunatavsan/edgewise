import CoreGraphics
import Foundation
import EdgewiseCore

/// What the island is showing.
enum HUDFace: Equatable, Sendable {
    case level, card, scrub, toast
}

/// The island's outline as five springs. While the island changes face they spring to the new shape, keeping their
/// speed if the face changes again mid-way; once there they follow the face's own shape exactly (a level plate
/// stretching under a finger), still measuring their speed, so the next change starts from it.
struct OutlineMotion {
    private var x = SpringValue(0, precision: 0.01)
    private var y = SpringValue(0, precision: 0.01)
    private var width = SpringValue(0, precision: 0.01)
    private var height = SpringValue(0, precision: 0.01)
    private var radius = SpringValue(0, precision: 0.01)
    private var spring = HUDSprings.morph
    private(set) var tracking = true

    var rect: CGRect {
        CGRect(
            x: snappedHalf(x.value), y: snappedHalf(y.value), width: snappedHalf(max(width.value, 1)),
            height: snappedHalf(max(height.value, 1)))
    }

    var cornerRadius: CGFloat { min(max(radius.value, 0), rect.height / 2) }

    var isSettled: Bool { tracking }

    mutating func jump(to rect: CGRect, radius: CGFloat, at time: Double) {
        x.set(rect.minX, at: time)
        y.set(rect.minY, at: time)
        width.set(rect.width, at: time)
        height.set(rect.height, at: time)
        self.radius.set(radius, at: time)
        tracking = true
    }

    mutating func morph(with spring: Spring) {
        self.spring = spring
        tracking = false
    }

    /// One frame: toward `rect`, or exactly on it once there.
    mutating func follow(_ rect: CGRect, radius: CGFloat, at time: Double) {
        if tracking {
            x.track(rect.minX, at: time)
            y.track(rect.minY, at: time)
            width.track(rect.width, at: time)
            height.track(rect.height, at: time)
            self.radius.track(radius, at: time)
            return
        }
        x.aim(rect.minX, spring, at: time)
        y.aim(rect.minY, spring, at: time)
        width.aim(rect.width, spring, at: time)
        height.aim(rect.height, spring, at: time)
        self.radius.aim(radius, spring, at: time)
        let springs = [x, y, width, height, self.radius]
        let close = zip(springs, [rect.minX, rect.minY, rect.width, rect.height, radius]).allSatisfy {
            abs($0.value - $1) < 0.25 && abs($0.velocity) < 4
        }
        if close { jump(to: rect, radius: radius, at: time) }
    }
}

/// Everything the island shows and how it moves, driven by explicit times: the controller feeds it the display's
/// frame times, the snapshot feeds it its own. It decides which face holds the island, how long each stays, and
/// which update waits for which; it owns no window and no timer.
///
/// One island, never two plates. A slide takes it at once, from a card too; a finger only resting on an edge does
/// not take it from anything. A card that arrives during a slide or a scrub waits for it to end; a card that a
/// slide, a scrub or a toast interrupted comes back after it for the rest of its time, if enough is left.
@MainActor struct HUDScene {
    private(set) var appearance = AppearanceSettings()
    /// Reduce Motion: no travel, no overshoot, the parts of a card together.
    var calm = false

    /// The moment everything was last advanced to, in the display's clock (seconds, `CACurrentMediaTime`).
    private(set) var time = 0.0
    /// The wall clock at `time`, for the song's position.
    private var dateOffset = Date.timeIntervalSinceReferenceDate

    /// The face that holds the island; nil while it leaves and while hidden.
    private(set) var face: HUDFace?
    /// The face whose shape the outline has, which stays while the island leaves.
    private(set) var shape: HUDFace?
    private(set) var leaving = false
    /// The glass: 0 out of sight, 1 in view.
    private(set) var presence = SpringValue(0)
    private(set) var outline = OutlineMotion()
    /// How much of each face's content is in view while the island turns from one into another.
    private(set) var levelShare = SpringValue(0)
    private(set) var cardShare = SpringValue(0)
    private(set) var scrubShare = SpringValue(0)
    private(set) var toastShare = SpringValue(0)

    private(set) var level = LevelFace()
    private(set) var card = CardFace()
    private(set) var scrub = ScrubFace()
    private(set) var toast = ToastFace()

    /// When the face on show leaves (a level lingering after the finger, a card's time, a toast's).
    private var leaveAt: Double?
    /// When a pull nobody holds springs back.
    private var relaxAt: Double?
    /// When the resumed sign dissolves.
    private var signAt: Double?
    /// A card that waits for a slide or a scrub, or that one interrupted: the time it has left, when it last
    /// changed, and whether it was ever on show.
    private var waitingCard: (remaining: Double, changed: Double, seen: Bool)?

    // MARK: Geometry

    /// The island's anchor in the panel (top left origin): the middle of its bottom edge, or its centre.
    var anchor: CGPoint {
        let size = PanelLayout.size
        return CGPoint(
            x: size.width / 2,
            y: appearance.position == .bottom ? size.height - PanelLayout.margin : size.height / 2)
    }

    /// A face's own outline at this moment, and its corner radius.
    func box(for face: HUDFace) -> (rect: CGRect, radius: CGFloat) {
        switch face {
        case .level:
            let height = level.height
            let squeeze = level.squeeze
            let top = top(for: height) + squeeze
            let rect = CGRect(
                x: anchor.x - LevelLayout.width / 2, y: top, width: max(LevelLayout.width + level.reach, 1),
                height: height - squeeze * 2)
            return (rect, level.radius)
        case .card:
            let size = CardLayout.size
            return (CGRect(x: anchor.x - size.width / 2, y: top(for: size.height), width: size.width,
                height: size.height), CardLayout.radius)
        case .scrub:
            let width = ScrubLayout.width(visible: scrub.visible)
            return (CGRect(x: anchor.x - width / 2, y: top(for: ScrubLayout.height), width: width,
                height: ScrubLayout.height), ScrubLayout.radius)
        case .toast:
            let size = toastSize
            return (CGRect(x: anchor.x - size.width / 2, y: top(for: size.height), width: size.width,
                height: size.height), min(size.height / 2, 24))
        }
    }

    private func top(for height: CGFloat) -> CGFloat {
        appearance.position == .bottom ? anchor.y - height : (anchor.y - height / 2).rounded()
    }

    var toastSize: CGSize {
        let assets = HUDAssets.shared
        let detail = toast.toast.failure
        let text = max(
            assets.width(toast.toast.title, .toastTitle), detail.map { assets.width($0, .toastDetail) } ?? 0)
        let width = ToastLayout.paddingX * 2 + ToastLayout.symbolBox + ToastLayout.gap + text.rounded(.up)
        return CGSize(
            width: min(max(width, ToastLayout.minWidth), ToastLayout.maxWidth),
            height: detail == nil ? ToastLayout.height : ToastLayout.detailHeight)
    }

    /// The glass's opacity for the island's presence: it runs ahead of the spring, so a touch shows at once.
    var plateOpacity: Double { 1 - pow(1 - clamp01(presence.value), 1.6) }

    // MARK: State

    /// On screen: in view, on its way in or on its way out.
    var isUp: Bool { face != nil || leaving }

    /// Something moves: the display link has to run.
    var isMoving: Bool {
        guard isUp else { return false }
        return !presence.isSettled || !outline.isSettled || !levelShare.isSettled || !cardShare.isSettled
            || !scrubShare.isSettled || !toastShare.isSettled || !level.isSettled || !card.isSettled
            || !scrub.isSettled || !toast.isSettled
    }

    /// The next moment something happens without an update: a face's time runs out, a pull springs back, the
    /// progress line moves a pixel or its clock a second.
    var nextDeadline: Double? {
        var times = [leaveAt, relaxAt, signAt].compactMap { $0 }
        if let tick = progressTick { times.append(tick) }
        return times.min()
    }

    /// While a song plays on the card, the moment its line next moves a device pixel or its times change.
    private var progressTick: Double? {
        guard isUp, shape == .card, let song = card.current, song.isPlaying,
            let duration = song.item.duration, duration > 0, let position = song.position(at: time)
        else { return nil }
        let rate = max(song.item.rate, 0.1)
        let nextSecond = (position.rounded(.down) + 1 - position) / rate
        // The line is about 200 points long, 400 pixels on a Retina panel.
        let pixel = duration / 400 / rate
        return time + max(min(nextSecond, pixel), 1.0 / 30)
    }

    func date(at moment: Double) -> Date {
        Date(timeIntervalSinceReferenceDate: dateOffset + moment)
    }

    // MARK: Settings

    mutating func configure(_ appearance: AppearanceSettings, at now: Double) {
        let moved = appearance.position != self.appearance.position
        self.appearance = appearance
        advance(to: max(now, time))
        if !appearance.showHUD, face == .level { leave(quickly: true) }
        if !appearance.showSongCard, face == .card, card.failure == nil { leave(quickly: true) }
        // The anchor moved: the island stands in its new place at once.
        if moved, let shape {
            let box = box(for: shape)
            outline.jump(to: box.rect, radius: box.radius, at: time)
        }
    }

    // MARK: Updates

    mutating func apply(_ update: HUDUpdate, at now: Double, date: Date) {
        let moment = max(now, time)
        dateOffset = date.timeIntervalSinceReferenceDate - now
        advance(to: moment)
        switch update {
        case .level(let next): showLevel(next)
        case .media(let next): showMedia(next)
        case .scrub(let next): showScrub(next)
        case .placement: break  // TODO(wave4/hud): the old HUD is being replaced
        case .toast(let next): showToast(next, caution: false)
        case .hide(let immediately): hide(immediately: immediately)
        }
    }

    private mutating func showLevel(_ next: LevelHUD) {
        guard appearance.showHUD, next.action != .off else { return }
        if next.phase == .peek {
            guard appearance.showOnTouch else { return }
            // A finger resting on an edge does not take the island from anything else; the slide that follows does.
            if let face, face != .level { return }
        }
        let continuing = face == .level && level.hud.action == next.action && level.hud.available == next.available
        level.show(next, animated: continuing, calm: calm, at: time)
        leaveAt = nil
        relaxAt = nil
        take(.level)
    }

    private mutating func showMedia(_ next: MediaHUD) {
        var failure: String?
        if case .failed(let message) = next.reason { failure = message }
        // Nothing playing: there is no card to show, only why nothing happened.
        guard next.item != nil else {
            return showToast(ActionToast(symbol: "music.note", title: failure ?? "Nothing is playing"), caution: true)
        }
        guard appearance.showSongCard else {
            if let failure { showToast(ActionToast(symbol: "exclamationmark.circle", title: failure), caution: true) }
            return
        }
        let assets = HUDAssets.shared
        let artwork = next.item?.artwork.flatMap { assets.artwork($0, id: next.item?.artworkID) }
        let iconColour = next.item?.bundleID.flatMap { assets.iconColour($0) }
        let hold = Self.hold(for: next.reason)
        let busy = (face == .level && level.hud.phase == .adjusting && leaveAt == nil)
            || (face == .scrub && scrub.isActive)
        if busy {
            // A slide or a scrub holds the island; the card waits for it.
            card.hold(next, artwork: artwork, iconColour: iconColour, calm: calm, at: time, date: date(at: time))
            waitingCard = (hold, time, false)
            return
        }
        waitingCard = nil
        leaveAt = time + hold
        signAt = next.reason == .resumed ? time + HUDTiming.resumedSign : nil
        if shape == .card, isUp, !card.songs.isEmpty {
            card.receive(next, artwork: artwork, iconColour: iconColour, calm: calm, at: time, date: date(at: time))
            if face != .card { take(.card) }
            return
        }
        let morphing = isUp && presence.value > 0.001
        card.arrive(
            next, artwork: artwork, iconColour: iconColour, lead: morphing ? HUDTiming.morphLead : 0, calm: calm,
            at: time, date: date(at: time))
        take(.card)
    }

    private mutating func showScrub(_ next: ScrubHUD) {
        guard !next.items.isEmpty else { return }
        switch next.phase {
        case .armed, .scrubbing:
            scrub.show(next, fresh: face != .scrub, calm: calm, at: time)
            leaveAt = nil
            take(.scrub)
        case .committed, .cancelled:
            guard face == .scrub else { return }
            scrub.show(next, fresh: false, calm: calm, at: time)
            leaveAt = time + (next.phase == .committed ? HUDTiming.scrubCommitLinger : HUDTiming.scrubCancelLinger)
        }
    }

    private mutating func showToast(_ next: ActionToast, caution: Bool) {
        toast.show(next, caution: caution, calm: calm, at: time)
        leaveAt = time + (next.failure == nil && !caution ? HUDTiming.toastHold : HUDTiming.toastFailureHold)
        take(.toast)
    }

    private mutating func hide(immediately: Bool) {
        if immediately {
            waitingCard = nil
            guard isUp else { return }
            return leave(quickly: true)
        }
        switch face {
        case .level:
            let linger =
                level.hud.phase == .peek ? min(appearance.hideDelay, HUDTiming.peekLinger) : appearance.hideDelay
            leaveAt = time + linger
            // A pull left standing (a key pressed at the wall, a slide that ended mid-pull) holds for a moment and
            // springs back.
            if level.hud.stretch > 0, level.hud.boost == nil { relaxAt = time + HUDTiming.nudgeHold }
        case .scrub where scrub.isActive:
            scrub.cancel(at: time)
            leaveAt = time + HUDTiming.scrubCancelLinger
        default:
            // A card and a toast keep their own time.
            break
        }
    }

    private static func hold(for reason: MediaHUD.Reason) -> Double {
        switch reason {
        case .changed, .next, .previous: HUDTiming.cardHold
        case .paused, .resumed: HUDTiming.cardHold * HUDTiming.brief
        case .skipped: HUDTiming.skipHold
        case .failed: HUDTiming.failureHold
        }
    }

    // MARK: The island

    /// Gives the island to `next`: brings it into view, or turns it from the face it shows into this one.
    private mutating func take(_ next: HUDFace) {
        if face == next, !leaving { return }
        if face == .card, next != .card { setCardAside() }
        let wasVisible = isUp && presence.value > 0.001
        let previous = shape
        face = next
        leaving = false
        presence.aim(1, HUDSprings.enter, at: time)
        let box = box(for: next)
        if wasVisible, let previous, previous != next {
            // The island turns: the old face's content goes, the new one's comes a moment later, and the outline
            // springs into the new shape. Under Reduce Motion the shape changes at once and only the content fades.
            for other in Self.faces where other != next { self[share: other].aim(0, HUDSprings.fadeOut, at: time) }
            let lead = next == .card || calm ? 0 : HUDTiming.faceLead
            self[share: next].aim(1, HUDSprings.fadeIn, at: time, after: lead)
            if calm {
                outline.jump(to: box.rect, radius: box.radius, at: time)
            } else {
                outline.morph(with: next == .card || next == .toast ? HUDSprings.morph : HUDSprings.yield)
            }
        } else if !wasVisible {
            outline.jump(to: box.rect, radius: box.radius, at: time)
            for other in Self.faces { self[share: other].set(other == next ? 1 : 0, at: time) }
        } else {
            self[share: next].aim(1, HUDSprings.fadeIn, at: time)
        }
        shape = next
    }

    /// The card gives the island to something else: its time stops and waits.
    private mutating func setCardAside() {
        let remaining = max((leaveAt ?? time) - time, 0)
        waitingCard = (remaining, time, true)
        leaveAt = nil
        signAt = nil
    }

    /// The island goes: a card's words first, then its cover, then the glass; anything else dissolves together.
    private mutating func leave(quickly: Bool) {
        let wasCard = face == .card || (face == nil && shape == .card)
        face = nil
        leaving = true
        leaveAt = nil
        relaxAt = nil
        signAt = nil
        let spring = quickly ? HUDSprings.leaveNow : HUDSprings.leave
        if wasCard {
            card.depart(calm: calm || quickly, at: time)
            presence.aim(0, spring, at: time, after: calm || quickly ? 0 : HUDTiming.glassAfterWords)
        } else {
            presence.aim(0, spring, at: time)
        }
    }

    /// The face on show has had its time. A card that waits takes the island back for the rest of its time, if
    /// enough is left and it is still fresh; otherwise the island goes.
    private mutating func expire() {
        leaveAt = nil
        if face != .card, let waiting = waitingCard {
            waitingCard = nil
            if waiting.remaining >= HUDTiming.returnAtLeast, time - waiting.changed < HUDTiming.staleAfter,
                !card.songs.isEmpty, appearance.showSongCard
            {
                if !waiting.seen { card.restage(lead: HUDTiming.morphLead, calm: calm, at: time) }
                leaveAt = time + waiting.remaining
                take(.card)
                return
            }
        }
        leave(quickly: false)
    }

    private static let faces: [HUDFace] = [.level, .card, .scrub, .toast]

    private subscript(share face: HUDFace) -> SpringValue {
        get {
            switch face {
            case .level: levelShare
            case .card: cardShare
            case .scrub: scrubShare
            case .toast: toastShare
            }
        }
        set {
            switch face {
            case .level: levelShare = newValue
            case .card: cardShare = newValue
            case .scrub: scrubShare = newValue
            case .toast: toastShare = newValue
            }
        }
    }

    // MARK: Time

    /// Moves everything to `moment`, acting on every deadline passed on the way at its own time.
    mutating func advance(to moment: Double) {
        while let due = [leaveAt, relaxAt, signAt].compactMap({ $0 }).min(), due <= moment {
            step(to: max(due, time))
            if due == relaxAt {
                relaxAt = nil
                level.relax(calm: calm, at: time)
            } else if due == signAt {
                signAt = nil
                card.settleSign(calm: calm, at: time)
            } else {
                expire()
            }
        }
        step(to: max(moment, time))
    }

    private mutating func step(to moment: Double) {
        time = moment
        presence.advance(to: moment)
        levelShare.advance(to: moment)
        cardShare.advance(to: moment)
        scrubShare.advance(to: moment)
        toastShare.advance(to: moment)
        level.advance(to: moment)
        card.advance(to: moment)
        scrub.advance(to: moment)
        toast.advance(to: moment)
        level.tidy()
        if let shape {
            let box = box(for: shape)
            outline.follow(box.rect, radius: box.radius, at: moment)
        }
        // Out of sight: the island is down, and the next one starts from nothing.
        if leaving, presence.isSettled, presence.value == 0, card.isSettled || shape != .card {
            leaving = false
            shape = nil
            waitingCard = nil
            card.clear()
        }
    }
}
