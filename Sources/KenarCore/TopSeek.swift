import Foundation

/// Why a sideways touch along the top edge did not become a seek. Logged, so the rule can be tuned from real use.
public enum SeekRejection: String, Sendable, Equatable {
    case typing, button, secondFinger, palm, crooked, late
    /// Moved before the hold that arms a seek was over: a pointer move, which starts the moment the finger lands.
    case hurried
    /// Landed below the top strip (but within `nearBand`): logged to tune the strip. `side` is no longer given (a
    /// top corner start may seek, 2026-12-13) and stays for old logs.
    case low, side
}

public enum SeekEvent: Sendable, Equatable {
    /// The finger rested on the strip long enough: a seek may start now (a light tick says so).
    case armed
    /// The finger took hold: the pointer stops, the song shows.
    case began
    /// Sideways travel since the finger landed, in millimetres, right positive.
    case moved(millimetres: Double)
    /// The finger lifted on the edge: seek by this much.
    case ended(millimetres: Double)
    /// Called off (the finger left the edge, a second finger, a click): no seek.
    case cancelled
    /// A top touch that went sideways but did not take hold.
    case passed(SeekRejection, millimetres: Double, landedMillimetres: Double)
}

/// A finger sliding sideways along the top edge of the trackpad moves through the playing song, like dragging a
/// progress line. It starts in the top strip, corners included (an edge slide goes up and down, a seek sideways, so
/// the two never take the same stroke), and has to go sideways and fairly straight soon after landing; a pointer
/// move that only passes through is let alone. The seek is applied when the finger lifts, so a scrub called off on
/// the way leaves the song where it was.
public struct TopSeek: Sendable {
    /// Share of the pad height, from the top edge, where the finger must land (`GestureThresholds.topBand`, about
    /// 17 mm). No touch in the 2026-12-13 recordings would have seeked with a strip up to 26 mm.
    public var startBand: Double
    /// Touches landing this far from the top are followed only to be logged as near misses (about 31 mm).
    public var nearBand = 0.5
    /// Dropping this share of the height below where the finger landed calls the seek off (about 12 mm): the way to
    /// let go without seeking is to slide down off the strip.
    public var dropBand = 0.16
    /// Anywhere lower than this share of the height from the top is off the strip too (about 38 mm).
    public var leaveBand = 0.6
    /// Sideways travel that starts a seek.
    public var activationMillimetres = 3.0
    /// Up and down may be at most this share of the sideways travel when the seek starts (0.75 would take a recorded
    /// pointer move, 2026-12-14). Checked on every frame of
    /// the activation window, not only at the first few millimetres: a finger settling as it lands first rolls a
    /// little up or down (the author's 5 mm seek at 21:25 was turned away as bent at 3 mm).
    public var straightness = 0.6
    /// Other touches lower than this share of the height from the top are a thumb or palm resting, not a second
    /// finger (the author's seeks at 16:25 on 2026-12-14 were called off by one).
    public var restBand = 0.5
    /// The seek must start this soon after it is armed; later, the finger was resting there.
    public var activationWindowMilliseconds = 800.0
    /// The finger has to rest this long on the strip, moving less than `holdToleranceMillimetres`, before a seek can
    /// start; 0 starts at once. A pointer move along the top is the very same stroke as a seek, but it starts moving
    /// as the finger lands: the author's pointer moves along the top kept jumping the song (2026-12-14). Set by
    /// `SwipeSettings.seekHold`.
    public var holdMilliseconds = 200.0
    public var holdToleranceMillimetres = 1.0
    /// The top edge lies under the space bar: no seek this soon after a key press.
    public var keyQuietMilliseconds = 750.0
    public var maximumContactSize: Double
    /// Share of the width at either side that belongs to the edge slides.
    public var sideBand: Double
    public var surface: Surface

    private struct Track: Sendable {
        var id: Int
        var down: Double
        var startX: Double
        var startY: Double
        var x: Double
        var y: Double
        var active = false
        var rejection: SeekRejection?
        /// When the hold was over; nil until then.
        var armedAt: Double?
    }

    private var track: Track?
    private var present: Set<Int> = []

    public init(thresholds: GestureThresholds = GestureThresholds(), surface: Surface = .macBookPro14) {
        maximumContactSize = thresholds.maxContactSize
        sideBand = thresholds.band
        startBand = thresholds.topBand
        self.surface = surface
    }

    public var isActive: Bool { track?.active == true }

    public var activeID: Int? { track.flatMap { $0.active ? $0.id : nil } }

    /// Seconds of song for `millimetres` of sideways travel: about the whole song over 100 mm, no coarser than 2 s
    /// and no finer than half a second a millimetre.
    public static func seconds(forMillimetres millimetres: Double, duration: Double) -> Double {
        millimetres * min(max(duration / 100, 0.5), 2)
    }

    public mutating func reset() {
        track = nil
        present = []
    }

    /// Lets the touch on the pad go without a seek (nothing is playing, or the setting is off).
    public mutating func abandon() {
        guard var current = track else { return }
        current.active = false
        current.rejection = current.rejection ?? .late
        track = current
    }

    /// Feeds one frame. `sliding` is true while an edge slide is running.
    public mutating func feed(_ frame: Frame, sliding: Bool) -> [SeekEvent] {
        let before = present
        present = Set(frame.contacts.map(\.id))

        if var current = track {
            guard let contact = frame.contacts.first(where: { $0.id == current.id }), !contact.lifting else {
                track = nil
                return finish(current)
            }
            let travel = (contact.x - current.startX) * surface.widthMillimetres
            let others = frame.contacts.contains { $0.id != current.id && !$0.lifting && 1 - $0.y < restBand }
            let fromTop = (1 - contact.y)
            // A finger rarely runs dead level: only a clear drop below where it landed (or far down the pad) is
            // leaving the strip. The author's seeks landed 5-12 mm down and arced (2026-12-13).
            let left = fromTop - (1 - current.startY) > dropBand || fromTop > leaveBand
            if current.active {
                if others || frame.buttonDown || left || sliding {
                    track = nil
                    return [.cancelled]
                }
                current.x = contact.x
                current.y = contact.y
                track = current
                return [.moved(millimetres: travel)]
            }
            guard current.rejection == nil else {
                current.x = contact.x
                current.y = contact.y
                track = current
                return []
            }
            let rise = abs(contact.y - current.startY) * surface.heightMillimetres
            current.rejection =
                others ? .secondFinger
                : frame.buttonDown ? .button
                : contact.size > maximumContactSize ? .palm
                : nil
            current.x = contact.x
            current.y = contact.y
            if current.rejection == nil, current.armedAt == nil {
                let moved = hypot(travel, rise)
                if moved > holdToleranceMillimetres {
                    current.rejection = .hurried
                } else if frame.time - current.down >= holdMilliseconds {
                    current.armedAt = frame.time
                    track = current
                    return holdMilliseconds > 0 ? [.armed] : []
                }
                track = current
                return []
            }
            if current.rejection == nil, abs(travel) >= activationMillimetres {
                let bent = rise > straightness * abs(travel)
                if left {
                    current.rejection = .crooked
                } else if frame.time - (current.armedAt ?? current.down) > activationWindowMilliseconds {
                    current.rejection = bent ? .crooked : .late
                } else if bent {
                    // Not straight yet: keep watching until the window closes.
                    track = current
                    return []
                } else {
                    current.active = true
                    track = current
                    return [.began, .moved(millimetres: travel)]
                }
            }
            track = current
            return []
        }

        // A new touch is followed only when it is the only one on the pad and lands in the top strip.
        // A thumb or palm resting low on the pad does not count.
        let upper = frame.contacts.filter { 1 - $0.y < restBand }
        guard !sliding, upper.count == 1, let contact = upper.first, !contact.lifting,
            !before.contains(contact.id), 1 - contact.y <= nearBand
        else { return [] }
        let rejection: SeekRejection? =
            1 - contact.y > startBand ? .low
            : frame.buttonDown ? .button
            : frame.sinceKeyPress < keyQuietMilliseconds ? .typing
            : contact.size > maximumContactSize ? .palm
            : nil
        track = Track(
            id: contact.id, down: frame.time, startX: contact.x, startY: contact.y, x: contact.x, y: contact.y,
            rejection: rejection, armedAt: holdMilliseconds > 0 ? nil : frame.time)
        return []
    }

    private func finish(_ track: Track) -> [SeekEvent] {
        let travel = (track.x - track.startX) * surface.widthMillimetres
        if track.active { return [.ended(millimetres: travel)] }
        // A touch that hardly moved sideways is a rest or a tap, not a near miss worth reporting. One that went far
        // enough but never ran straight within its window lifted still bent.
        guard abs(travel) >= activationMillimetres else { return [] }
        let rejection = track.rejection ?? .crooked
        return [.passed(rejection, millimetres: travel, landedMillimetres: (1 - track.startY) * surface.heightMillimetres)]
    }
}
