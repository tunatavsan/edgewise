import CoreGraphics
import EdgewiseCore
import Foundation

/// A cover the card shows, decoded once. Compared by identity: the same decoded picture is the same cover.
final class HUDPicture: Equatable, @unchecked Sendable {
    let image: CGImage
    let key: String
    /// The colours the card glows with for this cover, worked out once with it.
    let palette: CoverPalette

    init(image: CGImage, key: String) {
        self.image = image
        self.key = key
        palette = CoverPalette.of(image)
    }

    static func == (lhs: HUDPicture, rhs: HUDPicture) -> Bool { lhs === rhs }

    /// What a song's cover is known by: its artwork id, or failing that the size and hash of its bytes; nil without
    /// artwork.
    static func key(for item: NowPlaying) -> String? {
        guard let data = item.artwork, !data.isEmpty else { return nil }
        return item.artworkID ?? "\(data.count)-\(data.hashValue)"
    }
}

/// What the island can show. Volume and brightness are apart so one can crossfade into the other; toasts take turns
/// in two slots so one toast can crossfade into the next.
enum IslandContent: Hashable {
    case volume, brightness, card, placement, scrub
    case toast(Int)
}

/// Everything the HUD shows and how it moves, as a function of time. Updates and the clock go in; `frame(at:)` says
/// where everything stands at any moment. It owns no window, timer or view: the controller feeds it the display's
/// frame times, snapshots and filmstrips feed it their own, and both draw the same frames.
///
/// The HUD is one island: a single glass surface at the bottom centre, above the Dock. It shows one content at a
/// time and the newest wins. When the content changes, the same surface morphs its width, height and corners on one
/// critically damped spring while the old content blurs and fades and the new one comes into focus. Window placement
/// also draws an outline on the screen where the window will land; nothing else leaves the island.
struct HUDTimeline {
    private(set) var appearance = AppearanceSettings()
    /// Reduce Motion: every change is a short crossfade and nothing travels.
    var calm = false
    /// The moment everything was last moved on to, on the display's clock (`CACurrentMediaTime`, seconds).
    private(set) var time = 0.0
    /// The wall clock is `time` plus this, for a song's position.
    private var dateOffset = Date.timeIntervalSinceReferenceDate

    private var island: IslandElement?
    // The contents on the island: the current one, and any still fading out. Each goes once it has faded.
    private var levels: [IslandContent: LevelElement] = [:]
    private var card: CardElement?
    private var placement: PlacementElement?
    private var scrub: ScrubElement?
    private var toasts: [ToastElement?] = [nil, nil]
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
    /// A pull nobody holds (a key pressed at the wall) stays out this long, then eases back.
    static let pullHold = 0.14
    /// The switcher after the finger lifts: the pick pulses, then the island goes.
    static let pickLinger = 0.2
    /// Window placement that could not be done keeps its reason on screen this long.
    static let failureLinger = 1.6
    /// A playing song's line and clock move on at least this often while the card shows.
    static let clockTick = 0.2

    // MARK: Settings

    mutating func configure(_ appearance: AppearanceSettings, at now: Double) {
        advance(to: max(now, time))
        self.appearance = appearance
        switch island?.current {
        case .volume, .brightness: if !appearance.showHUD { leave() }
        case .card: if !appearance.showSongCard { leave() }
        default: break
        }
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
        case .hide(let immediately): hideLevel(immediately: immediately)
        }
    }

    // MARK: The island

    /// The island's line moved down by `distance` points (a bar along the bottom came or went, so negative is up): it is
    /// drawn where it was and springs to the new line.
    mutating func shiftIsland(by distance: Double, at time: Double) {
        guard var island, abs(distance) > 0.5 else { return }
        island.lift.set(island.lift.value(at: time) + distance, at: time)
        island.lift.aim(0, Motion.islandMorph, at: time, calm: calm, label: "island shift")
        self.island = island
    }

    /// Puts `content` on the island: up from nothing, back while it leaves, or in place of what it shows. The content's
    /// element must be stored first; its size gives the island's.
    private mutating func present(_ content: IslandContent) {
        let shape = shape(of: content)
        guard var island else {
            var island = IslandElement(current: content, shape: shape)
            island.presence.aim(1, Motion.islandFade, at: time, calm: calm, label: "island in")
            island.lift.set(calm ? 0 : HUDMetrics.enterRise, at: time)
            island.lift.aim(0, Motion.islandIn, at: time, calm: calm, label: "island in")
            island.scale.set(calm ? 1 : HUDMetrics.enterScale, at: time)
            island.scale.aim(1, Motion.islandIn, at: time, calm: calm, label: "island in")
            self.island = island
            // Coming up, the content comes into focus out of a blur as the glass fades in, in place; under Reduce
            // Motion the island's own fade brings it.
            shown(content) { [time, calm] in
                guard !calm else { return $0.set(1, at: time) }
                $0.set(HUDMetrics.enterFocus, at: time)
                $0.aim(1, Motion.islandIn, at: time, label: "island in")
            }
            return
        }
        if island.leaving {
            // Back while it leaves: up again from where it is, with the speed it has.
            island.leaving = false
            island.presence.aim(1, Motion.islandIn, at: time, calm: calm, label: "island in")
            island.lift.aim(0, Motion.islandIn, at: time, calm: calm, label: "island in")
            island.scale.aim(1, Motion.islandIn, at: time, calm: calm, label: "island in")
        }
        let previous = island.current
        island.current = content
        island.width.follow(shape.size.width, Motion.islandMorph, at: time, calm: calm, label: "morph")
        island.height.follow(shape.size.height, Motion.islandMorph, at: time, calm: calm, label: "morph")
        island.radius.follow(shape.radius, Motion.islandMorph, at: time, calm: calm, label: "morph")
        self.island = island
        if previous != content {
            shown(previous) { [time, calm] in $0.aim(0, Motion.islandMorph, at: time, calm: calm, label: "content out") }
        }
        shown(content) { [time, calm] in $0.follow(1, Motion.islandMorph, at: time, calm: calm, label: "content in") }
    }

    /// The island goes: it fades and sinks a little, and everything on it goes with it.
    private mutating func leave() {
        guard var island, !island.leaving else { return }
        island.leaving = true
        island.leaveAt = nil
        island.presence.aim(0, Motion.islandOut, at: time, calm: calm, label: "island out")
        island.lift.aim(calm ? 0 : HUDMetrics.exitSink, Motion.islandOut, at: time, calm: calm, label: "island out")
        island.scale.aim(calm ? 1 : HUDMetrics.exitScale, Motion.islandOut, at: time, calm: calm, label: "island out")
        self.island = island
        // The content blurs away as the glass fades.
        shown(island.current) { [time, calm] in
            guard !calm else { return }
            $0.aim(0, Motion.islandOut, at: time, label: "island out")
        }
        placement?.outlineFade.aim(0, Motion.islandOut, at: time, calm: calm, label: "outline out")
    }

    /// When the island goes by itself, unless something new comes first.
    private mutating func hold(_ seconds: Double?) {
        island?.leaveAt = seconds.map { time + $0 }
    }

    /// The island's size and corner radius for `content`.
    private func shape(of content: IslandContent) -> (size: CGSize, radius: CGFloat) {
        switch content {
        case .volume, .brightness:
            return (HUDMetrics.level, HUDMetrics.level.height / 2)
        case .card:
            return (HUDMetrics.card, HUDMetrics.cardRadius)
        case .placement:
            return (placement?.size ?? PlacementFrame.size(aspect: 1.6), HUDMetrics.padRadius)
        case .scrub:
            let width = scrub?.width ?? HUDMetrics.stripMinWidth
            return (CGSize(width: width, height: HUDMetrics.stripHeight), HUDMetrics.stripRadius)
        case .toast(let slot):
            let size = toasts[slot]?.size ?? CGSize(width: HUDMetrics.toastMinWidth, height: HUDMetrics.toastHeight)
            return (size, size.height / 2)
        }
    }

    /// Runs `change` on how far `content` is shown, if it is on the island.
    private mutating func shown(_ content: IslandContent, _ change: (inout MotionTrack) -> Void) {
        switch content {
        case .volume, .brightness:
            if var element = levels[content] {
                change(&element.shown)
                levels[content] = element
            }
        case .card:
            if var element = card {
                change(&element.shown)
                card = element
            }
        case .placement:
            if var element = placement {
                change(&element.shown)
                placement = element
            }
        case .scrub:
            if var element = scrub {
                change(&element.shown)
                scrub = element
            }
        case .toast(let slot):
            if var element = toasts[slot] {
                change(&element.shown)
                toasts[slot] = element
            }
        }
    }

    // MARK: Levels

    private mutating func showLevel(_ hud: LevelHUD) {
        guard appearance.showHUD, hud.action != .off else { return }
        if hud.phase == .peek, !appearance.showOnTouch { return }
        let content: IslandContent = hud.action == .volume ? .volume : .brightness
        let name = hud.action == .volume ? "volume" : "brightness"
        let boosted = hud.boost != nil
        let device = hud.device.map { DeviceLabel(name: $0, kind: hud.deviceKind) }
        if var element = levels[content] {
            // The pull follows the finger; let go, it eases back.
            if abs(hud.stretch - element.stretch.target) > 1e-9 {
                if hud.stretch < element.stretch.target - 0.12 {
                    element.stretch.aim(hud.stretch, Motion.glide, at: time, calm: calm, label: "\(name) release")
                } else {
                    element.stretch.set(hud.stretch, at: time)
                }
            }
            if boosted != (element.boost.target == 1) {
                element.boost.aim(boosted ? 1 : 0, Motion.glide, at: time, calm: calm, label: "boost")
            }
            if let device, let shown = element.device, device != shown {
                element.previousDevice = shown
                element.deviceSwap.set(0, at: time)
                element.deviceSwap.aim(1, Motion.glide, at: time, calm: calm, label: "output swap")
            }
            if device != nil { element.device = device }
            element.level.follow(Ramp.unit(hud.level), Motion.levelFollow, at: time, calm: calm, label: "\(name) glide")
            element.boostLevel.follow(
                Ramp.unit(hud.boost ?? 0), Motion.levelFollow, at: time, calm: calm, label: "\(name) glide")
            element.hud = hud
            element.relaxAt = nil
            levels[content] = element
        } else {
            var element = LevelElement(hud: hud)
            element.stretch.set(hud.stretch, at: time)
            element.boost.set(boosted ? 1 : 0, at: time)
            element.level.set(Ramp.unit(hud.level), at: time)
            element.boostLevel.set(Ramp.unit(hud.boost ?? 0), at: time)
            element.device = device
            levels[content] = element
        }
        present(content)
        hold(appearance.hideDelay + Self.levelIdle)
    }

    /// The finger lifted from an edge (or a key was let go): the level stays for the hide delay, a touch that never
    /// slid for less.
    private mutating func hideLevel(immediately: Bool) {
        guard let island, !island.leaving, island.current == .volume || island.current == .brightness,
            var element = levels[island.current]
        else { return }
        if immediately { return leave() }
        let delay = appearance.hideDelay
        hold(element.hud.phase == .peek ? min(delay, Self.peekLinger) : delay)
        if element.hud.stretch > 0, element.hud.boost == nil {
            element.relaxAt = time + Self.pullHold
            levels[island.current] = element
        }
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

        guard var element = card else {
            var element = CardElement(media: hud, item: item, song: face, playing: playing)
            element.coverKey = HUDPicture.key(for: item)
            element.target = hud.targetPosition.map { ($0, time) }
            card = element
            present(.card)
            hold(Self.hold(for: hud.reason))
            if case .skipped(let total) = hud.reason { skipCount(total: total) }
            return
        }

        let before = displayedProgress(of: element, at: time)
        // The engine sends a card again when its cover arrives late: the same news, only with a picture.
        let again =
            hud.reason == element.media.reason && hud.side == element.media.side
            && hud.targetPosition == element.media.targetPosition && item.isSameItem(as: element.item)
        if !item.isSameItem(as: element.item) {
            // Another song: the card's content slides a few points the way the finger went as it crossfades, or rises
            // a little if the song changed by itself.
            element.previousSong = element.song
            element.previousTimes = times(of: element, at: time)
            element.song = face
            element.coverKey = HUDPicture.key(for: item)
            element.previousCover = nil
            element.coverSwap.set(1, at: time)
            let side = hud.side ?? (hud.reason == .previous ? -1 : hud.reason == .next ? 1 : nil)
            element.change = side.map { .sideways($0 < 0 ? -1 : 1) } ?? .rise
            element.songSwap.set(0, at: time)
            element.songSwap.aim(
                1, Motion.islandMorph, at: time, calm: calm, label: side == nil ? "song swap" : "song slide")
            element.correction.set(0, at: time)
            element.item = item
            element.target = hud.targetPosition.map { ($0, time) }
            element.leaveSkip(at: time, calm: calm)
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
                    element.leaveSkip(at: time, calm: calm)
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
            element.playSwap.aim(1, Motion.glide, at: time, calm: calm, label: "play state")
        }
        card = element
        // A late cover does not bring back a card another content has replaced, nor keep it longer.
        if again { return }
        present(.card)
        hold(Self.hold(for: hud.reason))
        if case .skipped(let total) = hud.reason { skipCount(total: total) }
    }

    /// A cover decoded after its card went up: it takes the placeholder's place quickly, if the card still shows its
    /// song.
    mutating func coverArrived(_ picture: HUDPicture, at now: Double) {
        advance(to: max(now, time))
        guard var element = card, element.coverKey == picture.key else { return }
        element.showCover(picture, at: time, calm: calm)
        card = element
    }

    /// A skip tap: the count takes the remaining time's place on the card, or counts on with a small pulse if it is
    /// there already.
    private mutating func skipCount(total: Double) {
        guard var element = card else { return }
        let forward = total == 0 ? (element.skip?.forward ?? true) : total > 0
        if var skip = element.skip, !skip.leaving {
            skip.total = total
            skip.forward = forward
            skip.bump.aim(0, Motion.bump, at: time, calm: calm, kick: Motion.bumpKick, label: "skip bump")
            element.skip = skip
        } else {
            var skip = element.skip ?? SkipElement(forward: forward, total: total, step: max(abs(total), 1))
            if skip.leaving { skip.step = max(abs(total), 1) }
            skip.leaving = false
            skip.forward = forward
            skip.total = total
            skip.presence.aim(1, Motion.glide, at: time, calm: calm, label: "skip in")
            element.skip = skip
        }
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

    /// The line and the clock as drawn at `moment`; nil without a length (a live stream).
    private func times(of element: CardElement, at moment: Double) -> SongTimes? {
        guard let shown = displayedProgress(of: element, at: moment), let duration = element.item.duration,
            duration > 0
        else { return nil }
        // The clock reads where the line is; the ghost shows where it is going.
        return SongTimes(progress: shown, elapsed: shown * duration, duration: duration)
    }

    // MARK: Window placement

    private mutating func showPlacement(_ hud: PlacementHUD) {
        guard !hud.layouts.isEmpty else { return }
        let selected = min(max(hud.selected, 0), hud.layouts.count - 1)
        let label = hud.failure ?? hud.layouts[selected].title
        let fresh = placement == nil || island?.current != .placement || island?.leaving != false
        if fresh {
            switch hud.phase {
            case .committed, .cancelled:
                // A lift with no strip on show (it never armed): only a failure is worth a word.
                guard hud.failure != nil else { return }
            case .armed, .scrubbing: break
            }
        }
        let target = hud.targets.indices.contains(selected) ? hud.targets[selected] : nil
        var element = placement ?? PlacementElement(hud: hud, label: label)
        if fresh { element.outlineFade.follow(1, Motion.glide, at: time, calm: calm, label: "outline in") }
        if let target {
            // The chosen window glides straight to its new place, in the little screen and on the real one; shown
            // afresh, it starts there.
            if fresh || !element.placed {
                element.place(target, at: time)
            } else {
                element.glide(to: target, at: time, calm: calm)
            }
        }
        element.pointerX.follow(hud.pointer.dx, Motion.levelFollow, at: time, calm: calm, label: "pointer")
        element.pointerY.follow(hud.pointer.dy, Motion.levelFollow, at: time, calm: calm, label: "pointer")
        if label != element.label {
            element.previousLabel = element.label
            element.label = label
            element.labelSwap.set(0, at: time)
            element.labelSwap.aim(1, Motion.glide, at: time, calm: calm, label: "label swap")
        }
        if fresh || hud.layouts != element.hud.layouts || hud.targets != element.hud.targets
            || hud.screen != element.hud.screen || hud.failure != element.hud.failure
        {
            element.measure(hud)
        }
        element.hud = hud
        placement = element
        present(.placement)
        switch hud.phase {
        case .armed, .scrubbing:
            hold(nil)
        case .committed:
            // The engine moves the window now: the outline fades as it goes, and so does the island.
            leave()
        case .cancelled:
            placement?.outlineFade.aim(0, Motion.islandOut, at: time, calm: calm, label: "outline out")
            if hud.failure != nil { hold(Self.failureLinger) } else { leave() }
        }
    }

    // MARK: Switcher

    private mutating func showScrub(_ hud: ScrubHUD) {
        guard !hud.items.isEmpty else { return }
        let selected = min(max(hud.selected, 0), hud.items.count - 1)
        let fresh = scrub == nil || island?.current != .scrub || island?.leaving != false
        if fresh, hud.phase != .armed, hud.phase != .scrubbing { return }
        var element = scrub ?? ScrubElement(hud: hud, index: Double(selected))
        let lead = min(max(hud.lead, -1), 1)
        element.highlight.follow(
            Double(selected) + lead * HUDMetrics.highlightLean, Motion.glide, at: time, calm: calm,
            label: "highlight glide")
        if hud.phase == .committed, element.hud.phase != .committed {
            element.pick.aim(0, Motion.bump, at: time, calm: calm, kick: Motion.bumpKick, label: "pick bump")
        }
        if fresh || hud.items != element.hud.items { element.width = ScrubFrame.width(of: hud.items) }
        element.hud = hud
        scrub = element
        present(.scrub)
        switch hud.phase {
        case .armed, .scrubbing: hold(nil)
        case .committed: hold(Self.pickLinger)
        case .cancelled: leave()
        }
    }

    // MARK: Toasts

    private mutating func showToast(_ toast: ActionToast, caution: Bool) {
        // The corner of a double tap (`ActionToast.corner`) is ignored: every toast shows in the island.
        let slot: Int
        if case .toast(let current) = island?.current {
            slot = 1 - current
        } else {
            // The slot nothing shows in, or the fainter of the two.
            let faint = toasts.map { $0?.shown.value(at: time) ?? -1 }
            slot = faint[0] <= faint[1] ? 0 : 1
        }
        toasts[slot] = ToastElement(id: serial, toast: toast, caution: caution)
        serial += 1
        present(.toast(slot))
        hold(caution ? Self.cautionHold : Self.toastHold)
    }

    // MARK: Time

    /// Something is on screen, coming or going.
    var isUp: Bool { island != nil }

    /// The changes on their way at `moment`, by name, for the display link and the frame log.
    func moving(at moment: Double) -> [String] {
        var names: [String] = []
        func check(_ track: MotionTrack) { if track.isMoving(at: moment) { names.append(track.label) } }
        if let island {
            [island.presence, island.lift, island.scale, island.width, island.height, island.radius].forEach(check)
        }
        for element in levels.values {
            [element.shown, element.stretch, element.boost, element.deviceSwap, element.level,
             element.boostLevel].forEach(check)
        }
        if let card {
            [card.shown, card.songSwap, card.playSwap, card.coverSwap, card.correction].forEach(check)
            if let skip = card.skip { [skip.presence, skip.bump].forEach(check) }
        }
        if let placement {
            [placement.shown, placement.x, placement.y, placement.width, placement.height, placement.pointerX,
             placement.pointerY, placement.outlineFade, placement.labelSwap].forEach(check)
        }
        if let scrub { [scrub.shown, scrub.highlight, scrub.pick].forEach(check) }
        for toast in toasts { if let toast { check(toast.shown) } }
        return names
    }

    /// The next moment something happens without an update: the island's time is up, a pull eases back, a playing
    /// song's clock moves on.
    var nextDeadline: Double? {
        var times: [Double] = []
        if let leaveAt = island?.leaveAt { times.append(leaveAt) }
        times += levels.values.compactMap(\.relaxAt)
        if let card, island?.current == .card, island?.leaving == false, card.playing, card.item.duration != nil {
            times.append(time + Self.clockTick)
        }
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
        consider(island?.leaveAt) { $0.leave() }
        for (content, element) in levels {
            consider(element.relaxAt) { timeline in
                guard var element = timeline.levels[content] else { return }
                element.relaxAt = nil
                element.stretch.aim(0, Motion.glide, at: timeline.time, calm: timeline.calm, label: "pull release")
                timeline.levels[content] = element
            }
        }
        return best
    }

    /// Drops what has gone: the whole island once it has faded out, and any content that has faded off it.
    private mutating func tidy() {
        guard let island else { return }
        if island.leaving, !island.presence.isMoving(at: time) {
            self.island = nil
            levels = [:]
            card = nil
            placement = nil
            scrub = nil
            toasts = [nil, nil]
            return
        }
        func gone(_ content: IslandContent, _ shown: MotionTrack) -> Bool {
            content != island.current && !shown.isMoving(at: time)
        }
        for (content, element) in levels where gone(content, element.shown) { levels[content] = nil }
        for content in Array(levels.keys) where !(levels[content]?.deviceSwap.isMoving(at: time) ?? true) {
            levels[content]?.previousDevice = nil
        }
        if let element = card {
            if gone(.card, element.shown) {
                card = nil
            } else {
                if !element.songSwap.isMoving(at: time) {
                    card?.previousSong = nil
                    card?.previousTimes = nil
                }
                if !element.playSwap.isMoving(at: time) { card?.wasPlaying = nil }
                if let skip = element.skip, skip.leaving, !skip.presence.isMoving(at: time) { card?.skip = nil }
            }
        }
        if let element = placement {
            if gone(.placement, element.shown) {
                placement = nil
            } else if !element.labelSwap.isMoving(at: time) {
                placement?.previousLabel = nil
            }
        }
        if let element = scrub, gone(.scrub, element.shown) { scrub = nil }
        for slot in 0..<2 {
            if let element = toasts[slot], gone(.toast(slot), element.shown) { toasts[slot] = nil }
        }
    }

    // MARK: Frames

    /// Where everything stands at `moment` (at or after `time`): what the views draw.
    func frame(at moment: Double) -> HUDFrame {
        var frame = HUDFrame(calm: calm)
        guard let island else { return frame }
        let current = island.current
        var stretch: CGFloat = 0
        if current == .volume || current == .brightness, let level = levels[current] {
            stretch = CGFloat(max(level.stretch.value(at: moment), 0)) * HUDMetrics.stretchReach
        }
        frame.island = IslandFrame(
            size: CGSize(width: island.width.value(at: moment) + stretch, height: island.height.value(at: moment)),
            radius: max(island.radius.value(at: moment), 0), opacity: Ramp.unit(island.presence.value(at: moment)),
            lift: calm ? 0 : island.lift.value(at: moment), scale: calm ? 1 : island.scale.value(at: moment),
            shift: stretch / 2)
        if let element = levels[.volume] { frame.volume = levelFrame(element, content: .volume, at: moment) }
        if let element = levels[.brightness] {
            frame.brightness = levelFrame(element, content: .brightness, at: moment)
        }
        if let card { frame.card = cardFrame(card, at: moment) }
        if let placement {
            frame.placement = placementFrame(placement, at: moment)
            frame.outline = outlineFrame(placement, island: island, at: moment)
        }
        if let scrub { frame.scrub = scrubFrame(scrub, at: moment) }
        for slot in 0..<2 {
            guard let toast = toasts[slot] else { continue }
            frame.toasts[slot] = ToastFrame(
                id: toast.id, toast: toast.toast, caution: toast.caution, size: toast.size,
                presence: presence(toast.shown, content: .toast(slot), at: moment))
        }
        return frame
    }

    /// How a content shows while it comes onto the island or fades off it: what arrives comes into focus and grows
    /// the last few percent; what leaves blurs as it fades, a little faster. Under Reduce Motion it only fades.
    private func presence(_ shown: MotionTrack, content: IslandContent, at moment: Double) -> ContentPresence {
        let value = Ramp.unit(shown.value(at: moment))
        if calm { return ContentPresence(opacity: value, blur: 0, scale: 1) }
        if content == island?.current {
            return ContentPresence(
                opacity: Ramp.between(value, 0.2, 1), blur: HUDMetrics.arrivingBlur * CGFloat(1 - value),
                scale: CGFloat(Ramp.mix(HUDMetrics.arrivingScale, 1, value)))
        }
        return ContentPresence(
            opacity: Ramp.between(value, 0.3, 1), blur: HUDMetrics.leavingBlur * CGFloat(1 - value), scale: 1)
    }

    private func levelFrame(_ element: LevelElement, content: IslandContent, at moment: Double) -> LevelFrame {
        let hud = element.hud
        // The bar never changes its scale: the normal range fills it, and the boost fills it a second time, in flame,
        // over the full bar. (Squeezing the normal range to make room for the boost read as the level jumping.)
        let level = Ramp.unit(element.level.value(at: moment))
        let boostLevel = Ramp.unit(element.boostLevel.value(at: moment))
        var cap: Double?
        var capOpacity = 0.0
        if hud.action == .volume, let limit = hud.cap {
            cap = Ramp.unit(limit)
            capOpacity = 1
        }
        let swap = element.deviceSwap.value(at: moment)
        return LevelFrame(
            hud: hud, presence: presence(element.shown, content: content, at: moment), level: level, fill: level,
            boostFill: boostLevel,
            stretch: max(element.stretch.value(at: moment), 0), boost: Ramp.unit(element.boost.value(at: moment)),
            cap: cap, capOpacity: capOpacity, device: element.device,
            previousDevice: swap < 1 ? element.previousDevice : nil, deviceSwap: Ramp.unit(swap))
    }

    private func cardFrame(_ element: CardElement, at moment: Double) -> CardFrame {
        let swap = element.songSwap.value(at: moment)
        let playSwap = element.playSwap.value(at: moment)
        let coverSwap = Ramp.unit(element.coverSwap.value(at: moment))
        let natural = naturalProgress(of: element, at: moment)
        let times = times(of: element, at: moment)
        var ghost: Double?
        if element.target != nil, let natural, let shown = times?.progress, abs(natural - shown) > 0.006 {
            ghost = natural
        }
        return CardFrame(
            presence: presence(element.shown, content: .card, at: moment), song: element.song,
            previousSong: swap < 1 ? element.previousSong : nil, change: element.change, songSwap: Ramp.unit(swap),
            playing: element.playing, wasPlaying: playSwap < 1 ? element.wasPlaying : nil,
            playSwap: Ramp.unit(playSwap), previousCover: coverSwap < 1 ? .some(element.previousCover) : nil,
            coverSwap: coverSwap, times: times, previousTimes: swap < 1 ? element.previousTimes : nil, ghost: ghost,
            skip: element.skip.map {
                SkipFrame(
                    forward: $0.forward, total: $0.total, step: $0.step,
                    presence: Ramp.unit($0.presence.value(at: moment)), bump: max($0.bump.value(at: moment), 0))
            })
    }

    private func placementFrame(_ element: PlacementElement, at moment: Double) -> PlacementFrame {
        let hud = element.hud
        let selected = min(max(hud.selected, 0), hud.layouts.count - 1)
        let swap = element.labelSwap.value(at: moment)
        var window: CGRect?
        if hud.failure == nil, element.placed, let screen = hud.screen, screen.width > 0, screen.height > 0 {
            let rect = element.rect(at: moment)
            window = CGRect(
                x: (rect.minX - screen.minX) / screen.width, y: (screen.maxY - rect.maxY) / screen.height,
                width: rect.width / screen.width, height: rect.height / screen.height)
        }
        return PlacementFrame(
            presence: presence(element.shown, content: .placement, at: moment), size: element.size,
            aspect: element.aspect, window: window,
            pointer: CGVector(dx: element.pointerX.value(at: moment), dy: element.pointerY.value(at: moment)),
            restore: hud.layouts[selected] == .restore, label: element.label,
            previousLabel: swap < 1 ? element.previousLabel : nil, labelSwap: Ramp.unit(swap),
            failed: hud.failure != nil)
    }

    /// Where the window will land, gliding straight from one target to the next; nil when nothing can be placed.
    private func outlineFrame(_ element: PlacementElement, island: IslandElement, at moment: Double) -> OutlineFrame? {
        guard element.hud.failure == nil, !element.hud.targets.isEmpty, element.placed else { return nil }
        let opacity = Ramp.unit(element.outlineFade.value(at: moment)) * Ramp.unit(island.presence.value(at: moment))
        return OutlineFrame(rect: element.rect(at: moment), opacity: opacity)
    }

    private func scrubFrame(_ element: ScrubElement, at moment: Double) -> ScrubFrame {
        let hud = element.hud
        let selected = min(max(hud.selected, 0), hud.items.count - 1)
        return ScrubFrame(
            presence: presence(element.shown, content: .scrub, at: moment), items: hud.items,
            width: element.width, selected: selected,
            highlight: element.highlight.value(at: moment), pick: max(element.pick.value(at: moment), 0),
            label: hud.items[selected].title)
    }
}

// MARK: - Elements

private struct IslandElement {
    var current: IslandContent
    /// 0 gone, 1 up: its opacity.
    var presence = MotionTrack(0)
    /// Points below its place: it rises into place and sinks a little as it goes.
    var lift = MotionTrack(0)
    var scale = MotionTrack(1)
    var width: MotionTrack
    var height: MotionTrack
    var radius: MotionTrack
    var leaving = false
    var leaveAt: Double?

    init(current: IslandContent, shape: (size: CGSize, radius: CGFloat)) {
        self.current = current
        width = MotionTrack(shape.size.width)
        height = MotionTrack(shape.size.height)
        radius = MotionTrack(shape.radius)
    }
}

private struct LevelElement {
    var hud: LevelHUD
    var shown = MotionTrack(0)
    var stretch = MotionTrack(0)
    /// 0 normal, 1 boosted: the gold.
    var boost = MotionTrack(0)
    /// The level and the boost as shown: each new value glides there instead of jumping.
    var level = MotionTrack(0)
    var boostLevel = MotionTrack(0)
    var device: DeviceLabel?
    var previousDevice: DeviceLabel?
    var deviceSwap = MotionTrack(1)
    var relaxAt: Double?

    init(hud: LevelHUD) { self.hud = hud }
}

private struct CardElement {
    var media: MediaHUD
    var item: NowPlaying
    var song: SongFace
    var shown = MotionTrack(0)
    /// The artwork the song's cover comes from (`HUDPicture.key(for:)`).
    var coverKey: String?
    var previousSong: SongFace?
    /// The line and clock of the song before, as they were when it changed.
    var previousTimes: SongTimes?
    var change = SongChange.rise
    var songSwap = MotionTrack(1)
    var playing: Bool
    var wasPlaying: Bool?
    var playSwap = MotionTrack(1)
    var previousCover: HUDPicture?
    var coverSwap = MotionTrack(1)
    /// Added to where the song is, and gliding to 0: the line glides over every jump instead of leaping.
    var correction = MotionTrack(0)
    /// A skip on its way: where playback will be, and when that was said.
    var target: (position: Double, at: Double)?
    var skip: SkipElement?

    init(media: MediaHUD, item: NowPlaying, song: SongFace, playing: Bool) {
        self.media = media
        self.item = item
        self.song = song
        self.playing = playing
    }

    /// A cover for the song shown: it replaces what is there (the placeholder, or a cover of the same song that
    /// changed) with a quick crossfade.
    mutating func showCover(_ picture: HUDPicture, at time: Double, calm: Bool) {
        guard picture != song.cover else { return }
        previousCover = song.cover
        song.cover = picture
        coverSwap.set(0, at: time)
        coverSwap.aim(1, Motion.hover, at: time, calm: calm, label: "cover in")
    }

    /// The skip count gives the remaining time its place back.
    mutating func leaveSkip(at time: Double, calm: Bool) {
        guard var skip, !skip.leaving else { return }
        skip.leaving = true
        skip.presence.aim(0, Motion.glide, at: time, calm: calm, label: "skip out")
        self.skip = skip
    }
}

private struct SkipElement {
    var forward: Bool
    var total: Double
    /// One tap's seconds: the first total of the run.
    var step: Double
    var presence = MotionTrack(0)
    /// The pulse of each tap: 0 at rest, up to `HUDMetrics.bump`.
    var bump = MotionTrack(0)
    var leaving = false
}

private struct PlacementElement {
    var hud: PlacementHUD
    var shown = MotionTrack(0)
    /// The chosen target, AppKit coordinates: it glides straight from one to the next.
    var x = MotionTrack(0)
    var y = MotionTrack(0)
    var width = MotionTrack(0)
    var height = MotionTrack(0)
    /// A target has been placed on the tracks.
    var placed = false
    /// The finger from where it rested (`PlacementHUD.pointer`), following it.
    var pointerX = MotionTrack(0)
    var pointerY = MotionTrack(0)
    var outlineFade = MotionTrack(0)
    var label: String
    var previousLabel: String?
    var labelSwap = MotionTrack(1)
    // Measured when the screen changes, not at every frame.
    var size = PlacementFrame.size(aspect: 1.6)
    var aspect: CGFloat = 1.6

    init(hud: PlacementHUD, label: String) {
        self.hud = hud
        self.label = label
        measure(hud)
    }

    mutating func measure(_ hud: PlacementHUD) {
        aspect = PlacementFrame.aspect(of: hud)
        size = PlacementFrame.size(aspect: aspect)
    }

    mutating func place(_ rect: CGRect, at time: Double) {
        x.set(rect.minX, at: time)
        y.set(rect.minY, at: time)
        width.set(rect.width, at: time)
        height.set(rect.height, at: time)
        placed = true
    }

    mutating func glide(to rect: CGRect, at time: Double, calm: Bool) {
        x.follow(rect.minX, Motion.outline, at: time, calm: calm, label: "outline glide")
        y.follow(rect.minY, Motion.outline, at: time, calm: calm, label: "outline glide")
        width.follow(rect.width, Motion.outline, at: time, calm: calm, label: "outline glide")
        height.follow(rect.height, Motion.outline, at: time, calm: calm, label: "outline glide")
    }

    func rect(at moment: Double) -> CGRect {
        CGRect(
            x: x.value(at: moment), y: y.value(at: moment), width: max(width.value(at: moment), 0),
            height: max(height.value(at: moment), 0))
    }
}

private struct ScrubElement {
    var hud: ScrubHUD
    var shown = MotionTrack(0)
    var highlight: MotionTrack
    var pick = MotionTrack(0)
    var width: CGFloat

    init(hud: ScrubHUD, index: Double) {
        self.hud = hud
        highlight = MotionTrack(index)
        width = ScrubFrame.width(of: hud.items)
    }
}

private struct ToastElement {
    let id: Int
    var toast: ActionToast
    var caution: Bool
    var shown = MotionTrack(0)
    let size: CGSize

    init(id: Int, toast: ActionToast, caution: Bool) {
        self.id = id
        self.toast = toast
        self.caution = caution
        size = ToastFrame.size(of: toast)
    }
}

// MARK: - Frames

/// The island at one moment.
struct IslandFrame: Equatable {
    var size: CGSize
    var radius: CGFloat
    var opacity: Double
    /// Points below its place: rising in, sinking out.
    var lift: CGFloat
    var scale: CGFloat
    /// Points right of the screen's centre: a pull widens the island to the right only.
    var shift: CGFloat
}

/// How one content shows on the island while it comes or goes.
struct ContentPresence: Equatable {
    var opacity: Double
    var blur: CGFloat
    var scale: CGFloat

    static let shown = ContentPresence(opacity: 1, blur: 0, scale: 1)
}

/// An output's name and kind, as the volume's caption shows it.
struct DeviceLabel: Equatable, Sendable {
    var name: String
    var kind: OutputKind?
}

struct LevelFrame: Equatable {
    var hud: LevelHUD
    var presence: ContentPresence
    /// The level as shown, gliding to each new one: what the number says.
    var level: Double
    /// The fill's tip on the bar: 0 at the left, 1 at the right.
    var fill: Double
    /// With the boost on, how far the flame fills the bar over the full normal range, 0…1.
    var boostFill: Double = 0
    /// How far the level is pulled past its wall, 0…1.
    var stretch: Double
    /// The boost coming on: 0 off, 1 on.
    var boost: Double
    /// A mark across the bar (a headphone limit), as a share of the bar.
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
    /// Next or previous: the content slides the way the finger went (+1 right, -1 left).
    case sideways(Double)
    /// The song changed by itself.
    case rise
}

struct SkipFrame: Equatable {
    var forward: Bool
    var total: Double
    var step: Double
    var presence: Double
    /// The pulse of the latest tap, as a share of the size.
    var bump: Double
}

struct CardFrame: Equatable {
    var presence: ContentPresence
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
    /// The line and the clock; nil without a length (a live stream).
    var times: SongTimes?
    /// The song before's, while it slides away.
    var previousTimes: SongTimes?
    /// Where a skip on its way will land, while the line is still gliding there.
    var ghost: Double?
    var skip: SkipFrame?
}

/// A song's progress line and clock at one moment.
struct SongTimes: Equatable {
    /// The line's tip, as a share of the song.
    var progress: Double
    var elapsed: Double
    var duration: Double
}

struct PlacementFrame: Equatable {
    var presence: ContentPresence
    /// The island's size for it.
    var size: CGSize
    /// The screen's width over its height, for the little screen.
    var aspect: CGFloat
    /// Where the chosen layout puts the window, within the screen in unit coordinates (y down), gliding from one to
    /// the next; nil when nothing can be placed.
    var window: CGRect?
    /// The finger from where it rested, as `PlacementHUD.pointer` gives it (x right, y up).
    var pointer: CGVector
    /// The chosen layout puts the window back where it was.
    var restore: Bool
    var label: String
    var previousLabel: String?
    var labelSwap: Double
    var failed: Bool
}

/// Where the window will land, in AppKit's global coordinates.
struct OutlineFrame: Equatable {
    var rect: CGRect
    var opacity: Double
}

struct ScrubFrame: Equatable {
    var presence: ContentPresence
    var items: [ScrubHUD.Item]
    var width: CGFloat
    var selected: Int
    var highlight: Double
    /// The pick's pulse as the finger lifts, as a share of the size.
    var pick: Double
    var label: String
}

struct ToastFrame: Equatable {
    var id: Int
    var toast: ActionToast
    var caution: Bool
    var size: CGSize
    var presence: ContentPresence
}

/// Everything the HUD draws at one moment.
struct HUDFrame: Equatable {
    var island: IslandFrame?
    var volume: LevelFrame?
    var brightness: LevelFrame?
    var card: CardFrame?
    var placement: PlacementFrame?
    var scrub: ScrubFrame?
    var toasts: [ToastFrame?] = [nil, nil]
    var outline: OutlineFrame?
    /// Reduce Motion: the views fade but do not travel.
    var calm: Bool

    init(calm: Bool) { self.calm = calm }

    var isEmpty: Bool { island == nil }

    /// This frame with every content `other` has and this one lacks: for building every view once at launch.
    func merging(_ other: HUDFrame) -> HUDFrame {
        var frame = self
        frame.island = island ?? other.island
        frame.volume = volume ?? other.volume
        frame.brightness = brightness ?? other.brightness
        frame.card = card ?? other.card
        frame.placement = placement ?? other.placement
        frame.scrub = scrub ?? other.scrub
        frame.toasts = zip(toasts, other.toasts).map { $0 ?? $1 }
        frame.outline = outline ?? other.outline
        return frame
    }
}
