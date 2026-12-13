import Foundation

/// Where along the bottom edge a tap landed: the left third, the middle or the right third.
public enum BottomZone: String, Sendable, Codable, Equatable {
    case left, middle, right
}

/// Why a short touch on the bottom edge did not act. Raw values go to the log.
public enum TapRejection: String, Sendable, Equatable {
    case typing, cooldown
}

/// A tap on the bottom edge, decided when the finger lifts.
public struct TapVerdict: Sendable, Equatable {
    public var zone: BottomZone
    /// nil acts; a rejected tap still had a tap's shape, so the click macOS makes of it is still not the user's.
    public var rejection: TapRejection?
    public var milliseconds: Double
    public var movementMillimetres: Double
}

/// A quick tap on the bottom edge: one finger, short, still, no physical press. With tap-to-click on, macOS also
/// clicks wherever the pointer is; `isHoldingTap` and `claimClick` let the app take that click back.
public struct BottomTap: Sendable {
    /// Share of the pad height, from the bottom edge, a tap must land in.
    public var band = 0.15
    public var maximumMilliseconds = 250.0
    public var maximumMovementMillimetres = 2.0
    /// A second tap this soon after one that acted does nothing (its click is still taken).
    public var cooldownMilliseconds = 300.0
    public var keyQuietMilliseconds: Double
    public var maximumContactSize: Double
    public var surface: Surface

    private struct Track: Sendable {
        var id: Int
        var down: Double
        var startX: Double
        var startY: Double
        var x: Double
        var y: Double
        var sinceKey: Double
        /// Still shaped like a tap: alone on the pad, finger-sized, never pressed, still, short so far.
        var tapLike = true
    }

    private var track: Track?
    private var present: Set<Int> = []
    private var lastActed = -Double.infinity

    public init(thresholds: GestureThresholds = GestureThresholds(), surface: Surface = .macBookPro14) {
        keyQuietMilliseconds = thresholds.keyQuietMilliseconds
        maximumContactSize = thresholds.maxContactSize
        self.surface = surface
    }

    public mutating func reset() {
        track = nil
        present = []
    }

    /// A finger is down on the bottom edge and, so far, shaped like a tap: a click arriving now may be this tap's.
    public var isHoldingTap: Bool { track?.tapLike ?? false }

    public func zone(atX x: Double) -> BottomZone {
        x < 1.0 / 3 ? .left : x > 2.0 / 3 ? .right : .middle
    }

    /// Feeds one frame; returns the verdict of a tap that lifted in it. The tap is decided on its first lifting
    /// frame: the click macOS makes of a tap comes as the finger leaves, and must not count as a press.
    /// `sliding` is true while an edge slide is running: a corner touch that drove one is no tap.
    public mutating func feed(_ frame: Frame, sliding: Bool = false) -> TapVerdict? {
        let before = present
        present = Set(frame.contacts.map(\.id))
        if var current = track {
            let others = frame.contacts.contains { $0.id != current.id && !$0.lifting }
            guard let contact = frame.contacts.first(where: { $0.id == current.id }), !contact.lifting else {
                track = nil
                // A finger landing as this one leaves makes it something other than a tap.
                return others || sliding ? nil : verdict(current, at: frame.time)
            }
            current.x = contact.x
            current.y = contact.y
            if current.tapLike,
                others || sliding || frame.buttonDown || contact.size > maximumContactSize
                    || movement(current) > maximumMovementMillimetres
                    || frame.time - current.down > maximumMilliseconds
            {
                current.tapLike = false
            }
            track = current
            return nil
        }
        let down = frame.contacts.filter { !$0.lifting }
        guard down.count == 1, let contact = down.first, !before.contains(contact.id),
            contact.y <= band, !frame.buttonDown, contact.size <= maximumContactSize
        else { return nil }
        track = Track(
            id: contact.id, down: frame.time, startX: contact.x, startY: contact.y, x: contact.x, y: contact.y,
            sinceKey: frame.sinceKeyPress)
        return nil
    }

    private func movement(_ track: Track) -> Double {
        hypot((track.x - track.startX) * surface.widthMillimetres, (track.y - track.startY) * surface.heightMillimetres)
    }

    private mutating func verdict(_ track: Track, at time: Double) -> TapVerdict? {
        guard track.tapLike, time - track.down <= maximumMilliseconds else { return nil }
        let rejection: TapRejection? =
            track.sinceKey < keyQuietMilliseconds ? .typing
            : time - lastActed < cooldownMilliseconds ? .cooldown
            : nil
        if rejection == nil { lastActed = time }
        return TapVerdict(
            zone: zone(atX: track.startX), rejection: rejection, milliseconds: time - track.down,
            movementMillimetres: movement(track))
    }
}
