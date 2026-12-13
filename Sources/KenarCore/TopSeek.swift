import Foundation

/// Why a sideways touch along the top edge did not become a seek. Logged, so the rule can be tuned from real use.
public enum SeekRejection: String, Sendable, Equatable {
    case typing, button, secondFinger, palm, crooked, late
    /// Landed below the top strip (but within `nearBand`), or in a side edge's strip: logged to tune the strip.
    case low, side
}

public enum SeekEvent: Sendable, Equatable {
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
/// progress line. It starts in the top strip, away from the side edges (they belong to the edge slides), and has to
/// go sideways and fairly straight soon after landing; a pointer move that only passes through is let alone. The
/// seek is applied when the finger lifts, so a scrub called off on the way leaves the song where it was.
public struct TopSeek: Sendable {
    /// Share of the pad height, from the top edge, where the finger must land (`GestureThresholds.topBand`, about
    /// 12 mm). No touch in the 2026-12-13 recordings would have seeked with a strip up to 15 mm.
    public var startBand: Double
    /// Touches landing this far from the top are followed only to be logged as near misses (about 23 mm).
    public var nearBand = 0.3
    /// Dropping this share of the height below where the finger landed calls the seek off (about 12 mm): the way to
    /// let go without seeking is to slide down off the strip.
    public var dropBand = 0.16
    /// Anywhere lower than this share of the height from the top is off the strip too (about 35 mm).
    public var leaveBand = 0.45
    /// Sideways travel that starts a seek.
    public var activationMillimetres = 3.0
    /// Up and down may be at most this share of the sideways travel when the seek starts.
    public var straightness = 0.6
    /// The seek must start this soon after the finger lands; later, it was resting there.
    public var activationWindowMilliseconds = 800.0
    /// The top edge lies under the space bar: no seek this soon after a key press.
    public var keyQuietMilliseconds = 1250.0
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
            let others = frame.contacts.contains { $0.id != current.id && !$0.lifting }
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
            if current.rejection == nil, abs(travel) >= activationMillimetres {
                if rise > straightness * abs(travel) || left {
                    current.rejection = .crooked
                } else if frame.time - current.down > activationWindowMilliseconds {
                    current.rejection = .late
                } else {
                    current.active = true
                    track = current
                    return [.began, .moved(millimetres: travel)]
                }
            }
            track = current
            return []
        }

        // A new touch is followed only when it is the only one on the pad and lands in the top strip, between the
        // side edges.
        guard !sliding, frame.contacts.count == 1, let contact = frame.contacts.first, !contact.lifting,
            !before.contains(contact.id), 1 - contact.y <= nearBand
        else { return [] }
        let rejection: SeekRejection? =
            1 - contact.y > startBand ? .low
            : contact.x <= sideBand || contact.x >= 1 - sideBand ? .side
            : frame.buttonDown ? .button
            : frame.sinceKeyPress < keyQuietMilliseconds ? .typing
            : contact.size > maximumContactSize ? .palm
            : nil
        track = Track(
            id: contact.id, down: frame.time, startX: contact.x, startY: contact.y, x: contact.x, y: contact.y,
            rejection: rejection)
        return []
    }

    private func finish(_ track: Track) -> [SeekEvent] {
        let travel = (track.x - track.startX) * surface.widthMillimetres
        if track.active { return [.ended(millimetres: travel)] }
        // A touch that hardly moved sideways is a rest or a tap, not a near miss worth reporting.
        guard abs(travel) >= activationMillimetres, let rejection = track.rejection else { return [] }
        return [.passed(rejection, millimetres: travel, landedMillimetres: (1 - track.startY) * surface.heightMillimetres)]
    }
}
