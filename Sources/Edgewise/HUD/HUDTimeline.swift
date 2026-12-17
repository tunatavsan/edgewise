import CoreGraphics
import EdgewiseCore
import Foundation

/// A cover the card shows, decoded once. Compared by identity: the same decoded picture is the same cover.
final class HUDPicture: Equatable, @unchecked Sendable {
    let image: CGImage
    let key: String

    init(image: CGImage, key: String) {
        self.image = image
        self.key = key
    }

    static func == (lhs: HUDPicture, rhs: HUDPicture) -> Bool { lhs === rhs }

    /// What a song's cover is known by: its artwork id, or failing that the size and hash of its bytes; nil without
    /// artwork.
    static func key(for item: NowPlaying) -> String? {
        guard let data = item.artwork, !data.isEmpty else { return nil }
        return item.artworkID ?? "\(data.count)-\(data.hashValue)"
    }
}

/// Everything the HUD shows and how it moves, as a function of time. Updates and the clock go in; `frame(at:)` says
/// where every part stands at any moment. It owns no window, timer or view: the controller feeds it the display's
/// frame times, snapshots and filmstrips feed it their own, and both draw the same frames.
///
/// Each part belongs to its own screen edge and lives on its own: the volume on the right, brightness on the left,
/// the song card above the Dock, window placement and the switcher under the notch, toasts in their corner. Several
/// can be up at once.
struct HUDTimeline {
    private(set) var appearance = AppearanceSettings()
    /// Reduce Motion: every change is a short crossfade and nothing travels.
    var calm = false
    /// The moment everything was last moved on to, on the display's clock (`CACurrentMediaTime`, seconds).
    private(set) var time = 0.0
    /// The wall clock is `time` plus this, for a song's position.
    private var dateOffset = Date.timeIntervalSinceReferenceDate

    private var levels: [HUDSide: LevelElement] = [:]
    private var card: CardElement?
    private var placement: PlacementElement?
    private var scrub: ScrubElement?
    private var toasts: [ToastElement] = []
    private var serial = 0

    // MARK: Timing

    /// Seconds a card stays after a song change; pauses and resumes say less and stay a shorter time.
    static let cardHold = 3.5
    static let playStateHold = 2.1
    static let skipHold = 2.4
    static let toastHold = 1.3
    static let cautionHold = 2.2
    /// A level whose finger never said it lifted (a preview, an engine that went quiet) leaves this long after its
    /// last update, plus the hide delay.
    static let levelIdle = 5.0
    /// A touch that never became a slide leaves sooner than the setting says.
    static let peekLinger = 0.45
    /// A pull nobody holds (a key pressed at the wall) stays out this long, then springs back.
    static let pullHold = 0.14
    /// The switcher after the finger lifts: a pick pops, then the strip goes.
    static let pickLinger = 0.2
    /// Window placement that could not be done keeps its reason on screen this long.
    static let failureLinger = 1.6
    /// A playing song's line and clock move on at least this often while the card is up.
    static let clockTick = 0.2

    // MARK: Settings

    mutating func configure(_ appearance: AppearanceSettings, at now: Double) {
        advance(to: max(now, time))
        self.appearance = appearance
        if !appearance.showHUD { for side in levels.keys { leaveLevel(side) } }
        if !appearance.showSongCard { leaveCard() }
    }

    // MARK: Updates

    /// Applies `update` at `now` (`date` is the wall clock then). `cover` is the decoded artwork of a media update's
    /// item, when it has one.
    mutating func apply(_ update: HUDUpdate, at now: Double, date: Date, cover: HUDPicture? = nil) {
        advance(to: max(now, time))
        dateOffset = date.timeIntervalSinceReferenceDate - time
        switch update {
        case .level(let hud): showLevel(hud)
        case .media(let hud): showMedia(hud, cover: cover)
        case .scrub(let hud): showScrub(hud)
        case .placement(let hud): showPlacement(hud)
        case .toast(let toast): showToast(toast, caution: toast.failure != nil)
        case .hide(let immediately): hideLevels(immediately: immediately)
        }
    }

    // MARK: Levels

    private mutating func showLevel(_ hud: LevelHUD) {
        guard appearance.showHUD, hud.action != .off else { return }
        if hud.phase == .peek, !appearance.showOnTouch { return }
        let side: HUDSide = hud.action == .volume ? .right : .left
        let name = hud.action == .volume ? "volume" : "brightness"
        let boosted = hud.boost != nil
        let device = hud.device.map { DeviceLabel(name: $0, kind: hud.deviceKind) }
        guard var element = levels[side], !element.leaving else {
            // Coming in, or back while it leaves: in from its edge, from wherever it is.
            var element = levels[side] ?? LevelElement(hud: hud, label: name)
            element.presence.aim(1, Motion.edgeIn, at: time, calm: calm, label: "\(name) in")
            element.leaving = false
            element.stretch.set(hud.stretch, at: time)
            element.boost.set(boosted ? 1 : 0, at: time)
            element.rescale.set(boosted ? 1 : 0, at: time)
            element.device = device
            element.previousDevice = nil
            element.deviceSwap.set(1, at: time)
            element.hud = hud
            element.leaveAt = time + appearance.hideDelay + Self.levelIdle
            element.relaxAt = nil
            levels[side] = element
            return
        }
        // The pull follows the finger; let go, it springs back with one ring.
        if abs(hud.stretch - element.stretch.target) > 1e-9 {
            if hud.stretch < element.stretch.target - 0.12 {
                element.stretch.aim(hud.stretch, Motion.release, at: time, calm: calm, label: "\(name) release")
            } else {
                element.stretch.set(hud.stretch, at: time)
            }
        }
        if boosted != (element.boost.target == 1) {
            element.boost.aim(
                boosted ? 1 : 0, boosted ? Motion.chipPop : Motion.out, at: time, calm: calm,
                label: boosted ? "boost snap" : "boost off")
            element.rescale.aim(boosted ? 1 : 0, Motion.glide, at: time, calm: calm, label: "boost rescale")
        }
        if let device, let shown = element.device, device != shown {
            element.previousDevice = shown
            element.deviceSwap.set(0, at: time)
            element.deviceSwap.aim(1, Motion.swap, at: time, calm: calm, label: "output swap")
        }
        if device != nil { element.device = device }
        element.hud = hud
        element.leaveAt = time + appearance.hideDelay + Self.levelIdle
        element.relaxAt = nil
        levels[side] = element
    }

    private mutating func hideLevels(immediately: Bool) {
        for side in levels.keys {
            guard var element = levels[side], !element.leaving else { continue }
            if immediately {
                leaveLevel(side)
                continue
            }
            let delay = appearance.hideDelay
            element.leaveAt = time + (element.hud.phase == .peek ? min(delay, Self.peekLinger) : delay)
            if element.hud.stretch > 0, element.hud.boost == nil { element.relaxAt = time + Self.pullHold }
            levels[side] = element
        }
    }

    private mutating func leaveLevel(_ side: HUDSide) {
        guard var element = levels[side], !element.leaving else { return }
        element.leaving = true
        element.leaveAt = nil
        element.relaxAt = nil
        element.presence.aim(0, Motion.out, at: time, calm: calm, label: "\(element.name) out")
        levels[side] = element
    }

    // MARK: Card

    private mutating func showMedia(_ hud: MediaHUD, cover: HUDPicture?) {
        var failure: String?
        if case .failed(let reason) = hud.reason { failure = reason }
        guard let item = hud.item else {
            return showToast(ActionToast(symbol: "music.note", title: failure ?? "Nothing is playing"), caution: true)
        }
        if let failure {
            return showToast(ActionToast(symbol: "exclamationmark.circle", title: failure), caution: true)
        }
        guard appearance.showSongCard else { return }
        let playing: Bool
        switch hud.reason {
        case .paused: playing = false
        case .resumed: playing = true
        default: playing = item.isPlaying
        }
        let face = SongFace(id: serial, item: item, cover: cover)
        serial += 1

        guard var element = card, !element.leaving else {
            var element = card ?? CardElement(media: hud, item: item, song: face, playing: playing)
            element.rise.aim(1, Motion.cardRise, at: time, calm: calm, label: "card rise")
            element.leaving = false
            element.media = hud
            element.item = item
            element.song = face
            element.coverKey = HUDPicture.key(for: item)
            element.previousSong = nil
            element.songSwap.set(1, at: time)
            element.playing = playing
            element.wasPlaying = nil
            element.playSwap.set(1, at: time)
            element.previousCover = nil
            element.coverSwap.set(1, at: time)
            element.correction.set(0, at: time)
            element.target = hud.targetPosition.map { ($0, time) }
            element.chips = []
            element.leaveAt = time + Self.hold(for: hud.reason)
            card = element
            if case .skipped(let total) = hud.reason { skipChip(total: total) }
            return
        }

        let before = displayedProgress(of: element, at: time)
        // The engine sends a card again when its cover arrives late: the same news, only with a picture.
        let again =
            hud.reason == element.media.reason && hud.side == element.media.side
            && hud.targetPosition == element.media.targetPosition && item.isSameItem(as: element.item)
        if !item.isSameItem(as: element.item) {
            // Another song: the old one leaves the way the finger went, or rises away if it changed by itself.
            element.previousSong = element.song
            element.song = face
            element.coverKey = HUDPicture.key(for: item)
            element.previousCover = nil
            element.coverSwap.set(1, at: time)
            let side = hud.side ?? (hud.reason == .previous ? -1 : hud.reason == .next ? 1 : nil)
            element.change = side.map { .sideways($0) } ?? .rise
            element.songSwap.set(0, at: time)
            element.songSwap.aim(
                1, side == nil ? Motion.swap : Motion.push, at: time, calm: calm,
                label: side == nil ? "song swap" : "song slide")
            element.correction.set(0, at: time)
            element.item = item
            element.target = hud.targetPosition.map { ($0, time) }
            for index in element.chips.indices { leaveChip(&element.chips[index]) }
        } else {
            if let cover { element.showCover(cover, at: time, calm: calm) }
            element.coverKey = HUDPicture.key(for: item)
            element.song.title = face.title
            element.song.artist = face.artist
            element.song.bundleID = face.bundleID
            element.item = item
            if !again {
                switch hud.reason {
                case .skipped:
                    // Where playback is going now; the line glides there from where it was.
                    if let position = hud.targetPosition { element.target = (position, time) }
                default:
                    element.target = hud.targetPosition.map { ($0, time) }
                    for index in element.chips.indices { leaveChip(&element.chips[index]) }
                }
            }
            // The line stays where it was drawn and glides to where the song now is, keeping its speed.
            if let before, let after = displayedProgress(of: element, at: time), abs(before - after) > 0.0005 {
                let carried = element.correction.value(at: time) + (before - after)
                element.correction.aim(0, Motion.glide, at: time, calm: calm, from: carried, label: "progress glide")
            }
        }
        element.media = hud
        if playing != element.playing {
            element.wasPlaying = element.playing
            element.playing = playing
            element.playSwap.set(0, at: time)
            element.playSwap.aim(1, Motion.chipPop, at: time, calm: calm, label: "play state")
        }
        if again {
            card = element
            return
        }
        element.leaveAt = time + Self.hold(for: hud.reason)
        card = element
        if case .skipped(let total) = hud.reason { skipChip(total: total) }
    }

    /// A cover decoded after its card went up: it takes the placeholder's place quickly, if the card still shows its
    /// song.
    mutating func coverArrived(_ picture: HUDPicture, at now: Double) {
        advance(to: max(now, time))
        guard var element = card, element.coverKey == picture.key else { return }
        element.showCover(picture, at: time, calm: calm)
        card = element
    }

    /// A skip tap: the chip on the tap's side pops out, or counts on and bounces if it is there already.
    private mutating func skipChip(total: Double) {
        guard var element = card else { return }
        let current = element.chips.last { !$0.leaving }
        let forward = total == 0 ? (current?.forward ?? true) : total > 0
        if let index = element.chips.lastIndex(where: { !$0.leaving && $0.forward == forward }) {
            element.chips[index].total = total
            element.chips[index].landed.aim(1, Motion.chipPop, at: time, calm: calm, kick: -3.5, label: "chip bump")
        } else {
            for index in element.chips.indices { leaveChip(&element.chips[index]) }
            var chip = ChipElement(forward: forward, total: total, step: max(abs(total), 1))
            chip.landed.aim(1, Motion.chipPop, at: time, calm: calm, label: "chip pop")
            element.chips.append(chip)
        }
        card = element
    }

    private func leaveChip(_ chip: inout ChipElement) {
        guard !chip.leaving else { return }
        chip.leaving = true
        chip.landed.aim(0, Motion.out, at: time, calm: calm, label: "chip out")
    }

    private mutating func leaveCard() {
        guard var element = card, !element.leaving else { return }
        element.leaving = true
        element.leaveAt = nil
        element.rise.aim(0, Motion.out, at: time, calm: calm, label: "card out")
        for index in element.chips.indices { leaveChip(&element.chips[index]) }
        card = element
    }

    private static func hold(for reason: MediaHUD.Reason) -> Double {
        switch reason {
        case .changed, .next, .previous: cardHold
        case .paused, .resumed: playStateHold
        case .skipped: skipHold
        case .failed: cautionHold
        }
    }

    /// Where the song is, as a share of its length, before any glide: the skip's destination while one is on its way.
    private func naturalProgress(of element: CardElement, at moment: Double) -> Double? {
        guard let duration = element.item.duration, duration > 0 else { return nil }
        let position: Double?
        if let target = element.target {
            position = target.position + (element.playing ? max(element.item.rate, 0) * (moment - target.at) : 0)
        } else {
            position = element.item.position(at: date(at: moment))
        }
        return position.map { Ramp.unit($0 / duration) }
    }

    private func displayedProgress(of element: CardElement, at moment: Double) -> Double? {
        naturalProgress(of: element, at: moment).map { Ramp.unit($0 + element.correction.value(at: moment)) }
    }

    func date(at moment: Double) -> Date { Date(timeIntervalSinceReferenceDate: dateOffset + moment) }

    // MARK: Top edge

    private mutating func showPlacement(_ hud: PlacementHUD) {
        guard !hud.layouts.isEmpty else { return }
        let selected = min(max(hud.selected, 0), hud.layouts.count - 1)
        let label = hud.failure ?? hud.layouts[selected].title
        if scrub != nil { leaveScrub() }
        var element: PlacementElement
        if let existing = placement, !existing.leaving {
            element = existing
        } else {
            switch hud.phase {
            case .committed, .cancelled:
                // A lift with no strip on show (it never armed): only a failure is worth a word.
                guard hud.failure != nil else { return }
            case .armed, .scrubbing: break
            }
            element = placement ?? PlacementElement(hud: hud, index: Double(selected), label: label)
            element.drop.aim(1, Motion.stripDrop, at: time, calm: calm, label: "strip drop")
            element.leaving = false
            element.previewFade.set(1, at: time)
            element.leaveAt = nil
        }
        let lead = min(max(hud.lead, -1), 1)
        element.highlight.follow(
            Double(selected) + lead * HUDMetrics.highlightLean, Motion.glide, at: time, calm: calm,
            label: "highlight glide")
        element.preview.follow(
            Double(selected) + lead * HUDMetrics.previewLean, Motion.windowMove, at: time, calm: calm,
            label: "preview glide")
        if label != element.label {
            element.previousLabel = element.label
            element.label = label
            element.labelSwap.set(0, at: time)
            element.labelSwap.aim(1, Motion.swap, at: time, calm: calm, label: "label swap")
        }
        element.hud = hud
        switch hud.phase {
        case .armed, .scrubbing:
            element.leaveAt = nil
        case .committed:
            // The engine moves the window now: the preview fades as it goes, the strip goes back up.
            element.previewFade.aim(0, Motion.out, at: time, calm: calm, label: "preview fade")
            placement = element
            return leavePlacement()
        case .cancelled:
            element.previewFade.aim(0, Motion.out, at: time, calm: calm, label: "preview fade")
            if hud.failure != nil {
                element.leaveAt = time + Self.failureLinger
            } else {
                placement = element
                return leavePlacement()
            }
        }
        placement = element
    }

    private mutating func leavePlacement() {
        guard var element = placement, !element.leaving else { return }
        element.leaving = true
        element.leaveAt = nil
        element.drop.aim(0, Motion.out, at: time, calm: calm, label: "strip out")
        placement = element
    }

    private mutating func showScrub(_ hud: ScrubHUD) {
        guard !hud.items.isEmpty else { return }
        let selected = min(max(hud.selected, 0), hud.items.count - 1)
        if placement != nil { leavePlacement() }
        var element: ScrubElement
        if let existing = scrub, !existing.leaving {
            element = existing
        } else {
            guard hud.phase == .armed || hud.phase == .scrubbing else { return }
            element = scrub ?? ScrubElement(hud: hud, index: Double(selected))
            element.drop.aim(1, Motion.stripDrop, at: time, calm: calm, label: "strip drop")
            element.leaving = false
            element.pick.set(0, at: time)
        }
        let lead = min(max(hud.lead, -1), 1)
        element.highlight.follow(
            Double(selected) + lead * HUDMetrics.highlightLean, Motion.glide, at: time, calm: calm,
            label: "highlight glide")
        element.hud = hud
        switch hud.phase {
        case .armed, .scrubbing:
            element.leaveAt = nil
        case .committed:
            element.pick.aim(1, Motion.chipPop, at: time, calm: calm, label: "pick pop")
            element.leaveAt = time + Self.pickLinger
        case .cancelled:
            scrub = element
            return leaveScrub()
        }
        scrub = element
    }

    private mutating func leaveScrub() {
        guard var element = scrub, !element.leaving else { return }
        element.leaving = true
        element.leaveAt = nil
        element.drop.aim(0, Motion.out, at: time, calm: calm, label: "strip out")
        scrub = element
    }

    // MARK: Toasts

    private mutating func showToast(_ toast: ActionToast, caution: Bool) {
        for index in toasts.indices where !toasts[index].leaving { leaveToast(index) }
        var element = ToastElement(id: serial, toast: toast, caution: caution)
        serial += 1
        element.presence.aim(1, Motion.chipPop, at: time, calm: calm, label: "toast in")
        element.leaveAt = time + (caution || toast.failure != nil ? Self.cautionHold : Self.toastHold)
        toasts.append(element)
        if toasts.count > 3 { toasts.removeFirst(toasts.count - 3) }
    }

    private mutating func leaveToast(_ index: Int) {
        toasts[index].leaving = true
        toasts[index].leaveAt = nil
        toasts[index].presence.aim(0, Motion.out, at: time, calm: calm, label: "toast out")
    }

    // MARK: Time

    /// Something is on screen, coming or going.
    var isUp: Bool { !levels.isEmpty || card != nil || placement != nil || scrub != nil || !toasts.isEmpty }

    /// The changes on their way at `moment`, by name, for the display link and the frame log.
    func moving(at moment: Double) -> [String] {
        var names: [String] = []
        func check(_ track: MotionTrack) { if track.isMoving(at: moment) { names.append(track.label) } }
        for element in levels.values {
            [element.presence, element.stretch, element.boost, element.rescale, element.deviceSwap].forEach(check)
        }
        if let card {
            [card.rise, card.songSwap, card.playSwap, card.coverSwap, card.correction].forEach(check)
            card.chips.forEach { check($0.landed) }
        }
        if let placement {
            [placement.drop, placement.highlight, placement.preview, placement.previewFade, placement.labelSwap]
                .forEach(check)
        }
        if let scrub { [scrub.drop, scrub.highlight, scrub.pick].forEach(check) }
        toasts.forEach { check($0.presence) }
        return names
    }

    /// The next moment something happens without an update: a part's time is up, a pull springs back, a playing
    /// song's clock moves on.
    var nextDeadline: Double? {
        var times: [Double] = []
        for element in levels.values { times += [element.leaveAt, element.relaxAt].compactMap { $0 } }
        if let card {
            if let leaveAt = card.leaveAt { times.append(leaveAt) }
            if !card.leaving, card.playing, card.item.duration != nil { times.append(time + Self.clockTick) }
        }
        times += [placement?.leaveAt, scrub?.leaveAt].compactMap { $0 }
        times += toasts.compactMap(\.leaveAt)
        return times.min()
    }

    /// Moves everything on to `moment`, acting on each deadline passed on the way at its own time.
    mutating func advance(to moment: Double) {
        while let (due, act) = firstDue(before: moment) {
            time = max(time, due)
            act(&self)
        }
        time = max(time, moment)
        tidy()
    }

    private func firstDue(before moment: Double) -> (Double, (inout HUDTimeline) -> Void)? {
        var best: (Double, (inout HUDTimeline) -> Void)?
        func consider(_ due: Double?, _ act: @escaping (inout HUDTimeline) -> Void) {
            guard let due, due <= moment, due < best?.0 ?? .infinity else { return }
            best = (due, act)
        }
        for (side, element) in levels {
            consider(element.leaveAt) { $0.leaveLevel(side) }
            consider(element.relaxAt) { timeline in
                guard var element = timeline.levels[side] else { return }
                element.relaxAt = nil
                element.stretch.aim(
                    0, Motion.release, at: timeline.time, calm: timeline.calm, label: "\(element.name) release")
                timeline.levels[side] = element
            }
        }
        consider(card?.leaveAt) { $0.leaveCard() }
        consider(placement?.leaveAt) { $0.leavePlacement() }
        consider(scrub?.leaveAt) { $0.leaveScrub() }
        for (index, toast) in toasts.enumerated() { consider(toast.leaveAt) { $0.leaveToast(index) } }
        return best
    }

    /// Drops what has left and settled out of sight.
    private mutating func tidy() {
        for (side, element) in levels where element.leaving && !element.presence.isMoving(at: time) {
            levels[side] = nil
        }
        if let element = card {
            if element.leaving, !element.rise.isMoving(at: time) {
                card = nil
            } else {
                card?.chips.removeAll { $0.leaving && !$0.landed.isMoving(at: time) }
                if !(card?.songSwap.isMoving(at: time) ?? true) { card?.previousSong = nil }
            }
        }
        if let element = placement, element.leaving, !element.drop.isMoving(at: time) { placement = nil }
        if let element = scrub, element.leaving, !element.drop.isMoving(at: time) { scrub = nil }
        toasts.removeAll { $0.leaving && !$0.presence.isMoving(at: time) }
    }

    // MARK: Frames

    /// Where everything stands at `moment` (at or after `time`): what the views draw.
    func frame(at moment: Double) -> HUDFrame {
        var frame = HUDFrame(calm: calm)
        for (side, element) in levels {
            let level = levelFrame(element, side: side, at: moment)
            if side == .left { frame.left = level } else { frame.right = level }
        }
        if let card { frame.card = cardFrame(card, at: moment) }
        if let placement { frame.placement = placementFrame(placement, at: moment) }
        if let scrub { frame.scrub = scrubFrame(scrub, at: moment) }
        frame.toasts = toasts.map {
            ToastFrame(id: $0.id, toast: $0.toast, caution: $0.caution, presence: $0.presence.value(at: moment))
        }
        return frame
    }

    private func levelFrame(_ element: LevelElement, side: HUDSide, at moment: Double) -> LevelFrame {
        let hud = element.hud
        let rescale = Ramp.unit(element.rescale.value(at: moment))
        let share = HUDMetrics.capShare
        let boosted = hud.boost.map { share + Ramp.unit($0) * (1 - share) } ?? Ramp.unit(hud.level) * share
        let fill = Ramp.unit(Ramp.mix(Ramp.unit(hud.level), boosted, rescale))
        var cap: Double?
        var capOpacity = 0.0
        if hud.action == .brightness, rescale > 0.001 {
            cap = share
            capOpacity = rescale
        } else if hud.action == .volume, let limit = hud.cap {
            cap = Ramp.unit(limit)
            capOpacity = 1
        }
        let swap = element.deviceSwap.value(at: moment)
        return LevelFrame(
            side: side, hud: hud, presence: element.presence.value(at: moment), fill: fill,
            stretch: max(element.stretch.value(at: moment), -0.2), boost: element.boost.value(at: moment),
            cap: cap, capOpacity: capOpacity, device: element.device,
            previousDevice: swap < 1 ? element.previousDevice : nil, deviceSwap: Ramp.unit(swap))
    }

    private func cardFrame(_ element: CardElement, at moment: Double) -> CardFrame {
        let swap = element.songSwap.value(at: moment)
        let playSwap = element.playSwap.value(at: moment)
        let coverSwap = Ramp.unit(element.coverSwap.value(at: moment))
        let natural = naturalProgress(of: element, at: moment)
        let shown = displayedProgress(of: element, at: moment)
        var ghost: Double?
        if element.target != nil, let natural, let shown, abs(natural - shown) > 0.006 { ghost = natural }
        let duration = element.item.duration
        // The clock reads where the line is; the ghost shows where it is going.
        let position = shown.flatMap { share in duration.map { share * $0 } }
        return CardFrame(
            rise: element.rise.value(at: moment), song: element.song,
            previousSong: swap < 1 ? element.previousSong : nil, change: element.change, songSwap: Ramp.unit(swap),
            playing: element.playing, wasPlaying: playSwap < 1 ? element.wasPlaying : nil, playSwap: playSwap,
            previousCover: coverSwap < 1 ? .some(element.previousCover) : nil, coverSwap: coverSwap,
            progress: shown, ghost: ghost, elapsed: position, duration: duration,
            chips: element.chips.map {
                ChipFrame(
                    forward: $0.forward, total: $0.total, step: $0.step, landed: $0.landed.value(at: moment))
            })
    }

    private func placementFrame(_ element: PlacementElement, at moment: Double) -> PlacementFrame {
        let hud = element.hud
        let count = hud.layouts.count
        let preview = min(max(element.preview.value(at: moment), 0), Double(max(count - 1, 0)))
        var rect: CGRect?
        if hud.failure == nil, hud.targets.count == count, count > 0 {
            let lower = Int(preview.rounded(.down))
            let upper = min(lower + 1, count - 1)
            rect = Ramp.mix(hud.targets[lower], hud.targets[upper], preview - Double(lower))
        }
        let swap = element.labelSwap.value(at: moment)
        return PlacementFrame(
            drop: element.drop.value(at: moment), layouts: hud.layouts, selected: min(max(hud.selected, 0), count - 1),
            highlight: element.highlight.value(at: moment), label: element.label,
            previousLabel: swap < 1 ? element.previousLabel : nil, labelSwap: Ramp.unit(swap),
            failed: hud.failure != nil, preview: rect, previewFade: Ramp.unit(element.previewFade.value(at: moment)),
            screen: hud.screen ?? hud.targets.first)
    }

    private func scrubFrame(_ element: ScrubElement, at moment: Double) -> ScrubFrame {
        let hud = element.hud
        let selected = min(max(hud.selected, 0), hud.items.count - 1)
        return ScrubFrame(
            drop: element.drop.value(at: moment), items: hud.items, selected: selected,
            highlight: element.highlight.value(at: moment), pick: element.pick.value(at: moment),
            label: hud.items[selected].title)
    }
}

// MARK: - Elements

private struct LevelElement {
    var hud: LevelHUD
    let name: String
    var presence: MotionTrack
    var stretch = MotionTrack(0)
    /// 0 normal, 1 boosted: the gold and the badge.
    var boost = MotionTrack(0)
    /// 0: the track is the normal range; 1: the normal range up to the cap line and the boost above it.
    var rescale = MotionTrack(0)
    var device: DeviceLabel?
    var previousDevice: DeviceLabel?
    var deviceSwap = MotionTrack(1)
    var leaving = false
    var leaveAt: Double?
    var relaxAt: Double?

    init(hud: LevelHUD, label: String) {
        self.hud = hud
        name = label
        presence = MotionTrack(0, label: "\(label) in")
    }
}

private struct CardElement {
    var media: MediaHUD
    var item: NowPlaying
    var song: SongFace
    /// The artwork the song's cover comes from (`HUDPicture.key(for:)`).
    var coverKey: String?
    var previousSong: SongFace?
    var change = SongChange.rise
    var songSwap = MotionTrack(1)
    var playing: Bool
    var wasPlaying: Bool?
    var playSwap = MotionTrack(1)
    var previousCover: HUDPicture?
    var coverSwap = MotionTrack(1)
    var rise = MotionTrack(0)
    /// Added to where the song is, and springing to 0: the line glides over every jump instead of leaping.
    var correction = MotionTrack(0)
    /// A skip on its way: where playback will be, and when that was said.
    var target: (position: Double, at: Double)?
    var chips: [ChipElement] = []
    var leaving = false
    var leaveAt: Double?

    /// A cover for the song shown: it replaces what is there (the placeholder, or a cover of the same song that
    /// changed) with a quick crossfade.
    mutating func showCover(_ picture: HUDPicture, at time: Double, calm: Bool) {
        guard picture != song.cover else { return }
        previousCover = song.cover
        song.cover = picture
        coverSwap.set(0, at: time)
        coverSwap.aim(1, Motion.hover, at: time, calm: calm, label: "cover in")
    }
}

private struct ChipElement {
    var forward: Bool
    var total: Double
    /// One tap's seconds: the first total of the run.
    var step: Double
    var landed = MotionTrack(0)
    var leaving = false
}

private struct PlacementElement {
    var hud: PlacementHUD
    var drop = MotionTrack(0)
    var highlight: MotionTrack
    var preview: MotionTrack
    var previewFade = MotionTrack(1)
    var label: String
    var previousLabel: String?
    var labelSwap = MotionTrack(1)
    var leaving = false
    var leaveAt: Double?

    init(hud: PlacementHUD, index: Double, label: String) {
        self.hud = hud
        highlight = MotionTrack(index)
        preview = MotionTrack(index)
        self.label = label
    }
}

private struct ScrubElement {
    var hud: ScrubHUD
    var drop = MotionTrack(0)
    var highlight: MotionTrack
    var pick = MotionTrack(0)
    var leaving = false
    var leaveAt: Double?

    init(hud: ScrubHUD, index: Double) {
        self.hud = hud
        highlight = MotionTrack(index)
    }
}

private struct ToastElement {
    let id: Int
    var toast: ActionToast
    var caution: Bool
    var presence = MotionTrack(0)
    var leaving = false
    var leaveAt: Double?
}

// MARK: - Frames

/// An output's name and kind, as the volume's tag shows it.
struct DeviceLabel: Equatable, Sendable {
    var name: String
    var kind: OutputKind?
}

struct LevelFrame: Equatable {
    var side: HUDSide
    var hud: LevelHUD
    /// 0 off screen at its edge, 1 in place; past 1 on the way in, as the spring overshoots.
    var presence: Double
    /// The fill's tip on the track: 0 at the bottom, 1 at the top.
    var fill: Double
    /// How far the capsule is pulled past its wall, 0…1 (a little below 0 as a release rings).
    var stretch: Double
    /// The boost coming on: 0 off, 1 on (past 1 as the badge pops).
    var boost: Double
    /// A line across the track (the system's cap with the boost on, a headphone limit), as a share of the track.
    var cap: Double?
    var capOpacity: Double
    var device: DeviceLabel?
    /// The output shown before a change, while the new one takes its place.
    var previousDevice: DeviceLabel?
    var deviceSwap: Double
}

/// One song as the card shows it.
struct SongFace: Equatable {
    var id: Int
    var title: String
    var artist: String
    var cover: HUDPicture?
    var bundleID: String?

    init(id: Int, item: NowPlaying, cover: HUDPicture?) {
        self.id = id
        title = item.title
        artist = item.artist.isEmpty ? item.album : item.artist
        self.cover = cover
        bundleID = item.bundleID
    }
}

enum SongChange: Equatable {
    /// Next or previous: the old song leaves the way the finger went (+1 right, -1 left), the new one comes from
    /// the other side.
    case sideways(Double)
    /// The song changed by itself.
    case rise
}

struct ChipFrame: Equatable {
    var forward: Bool
    var total: Double
    var step: Double
    var landed: Double
}

struct CardFrame: Equatable {
    var rise: Double
    var song: SongFace
    var previousSong: SongFace?
    var change: SongChange
    var songSwap: Double
    var playing: Bool
    /// The play state before a change, while the sign changes.
    var wasPlaying: Bool?
    var playSwap: Double
    /// The cover a late one replaces (`.some(nil)`: the placeholder), while it does.
    var previousCover: HUDPicture??
    var coverSwap: Double
    /// The line's tip, as a share of the song; nil without a length (a live stream).
    var progress: Double?
    /// Where a skip on its way will land, while the line is still gliding there.
    var ghost: Double?
    var elapsed: Double?
    var duration: Double?
    var chips: [ChipFrame]
}

struct PlacementFrame: Equatable {
    var drop: Double
    var layouts: [PlacementHUD.Layout]
    var selected: Int
    /// The highlight's place among the slots, in slots.
    var highlight: Double
    var label: String
    var previousLabel: String?
    var labelSwap: Double
    var failed: Bool
    /// Where the window would land, in AppKit's global coordinates; nil when nothing can be placed.
    var preview: CGRect?
    var previewFade: Double
    /// The screen it lands on (its visible frame).
    var screen: CGRect?
}

struct ScrubFrame: Equatable {
    var drop: Double
    var items: [ScrubHUD.Item]
    var selected: Int
    var highlight: Double
    /// The pick popping as the finger lifts.
    var pick: Double
    var label: String
}

struct ToastFrame: Equatable, Identifiable {
    var id: Int
    var toast: ActionToast
    var caution: Bool
    var presence: Double
}

/// Everything the HUD draws at one moment.
struct HUDFrame: Equatable {
    var left: LevelFrame?
    var right: LevelFrame?
    var card: CardFrame?
    var placement: PlacementFrame?
    var scrub: ScrubFrame?
    var toasts: [ToastFrame] = []
    /// Reduce Motion: the views fade but do not travel.
    var calm: Bool

    init(calm: Bool) { self.calm = calm }

    var isEmpty: Bool {
        left == nil && right == nil && card == nil && placement == nil && scrub == nil && toasts.isEmpty
    }
}

extension PlacementHUD.Layout {
    var title: String {
        switch self {
        case .leftHalf: "Left half"
        case .fill: "Fill"
        case .rightHalf: "Right half"
        }
    }
}
