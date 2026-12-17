import Foundation

/// Follows one short, still touch in a region (the bottom strip or a top corner square) and decides on its first
/// lifting frame whether it was a tap. It reports why when it was not, so every touch that landed leaves a verdict.
/// Frames fed to it have lifting contacts removed, so a contact that is missing has lifted.
struct TapTracker: Sendable {
    enum Region: Sendable, Equatable {
        /// Landing at most this share of the pad height from the bottom edge.
        case bottomStrip(height: Double)
        /// Landing in a square of this side (millimetres) at either top corner.
        case topCorners(millimetres: Double)
    }

    /// How one touch ended. `reason` is nil when it had a tap's shape.
    struct Outcome: Sendable {
        var startX: Double
        var startY: Double
        /// Frame time the touch landed and the decision was made.
        var down: Double
        var time: Double
        var milliseconds: Double
        var movementMillimetres: Double
        var sinceKey: Double
        var maxSize: Double
        var reason: String?
    }

    var region: Region
    var surface: Surface
    var maximumMilliseconds = 250.0
    var maximumMovementMillimetres = 2.0
    var maximumContactSize: Double

    private struct Track: Sendable {
        var id: Int
        var down: Double
        var startX: Double
        var startY: Double
        var x: Double
        var y: Double
        var sinceKey: Double
        var maxSize: Double
        /// Why it stopped being tap-shaped; nil while it is one.
        var reason: String?
    }

    private var track: Track?
    private var present: Set<Int> = []

    init(region: Region, surface: Surface, maximumContactSize: Double) {
        self.region = region
        self.surface = surface
        self.maximumContactSize = maximumContactSize
    }

    mutating func reset() {
        track = nil
        present = []
    }

    var isTracking: Bool { track != nil }

    /// A finger is down in the region and, so far, shaped like a tap.
    var isHolding: Bool { track.map { $0.reason == nil } ?? false }

    /// Marks the tracked touch as something else (it became a scrub, say) when it is `id`.
    mutating func disown(_ id: Int, reason: String) {
        if track?.id == id, track?.reason == nil { track?.reason = reason }
    }

    func contains(_ contact: Contact) -> Bool {
        switch region {
        case .bottomStrip(let height):
            return contact.y <= height
        case .topCorners(let millimetres):
            return (1 - contact.y) * surface.heightMillimetres <= millimetres
                && min(contact.x, 1 - contact.x) * surface.widthMillimetres <= millimetres
        }
    }

    private func movement(_ track: Track) -> Double {
        hypot((track.x - track.startX) * surface.widthMillimetres, (track.y - track.startY) * surface.heightMillimetres)
    }

    private func outcome(_ track: Track, at time: Double, reason: String?) -> Outcome {
        Outcome(
            startX: track.startX, startY: track.startY, down: track.down, time: time,
            milliseconds: time - track.down, movementMillimetres: movement(track), sinceKey: track.sinceKey,
            maxSize: track.maxSize, reason: reason)
    }

    /// Feeds one frame (lifting contacts already removed). `sliding` is true while an edge slide runs.
    mutating func feed(_ frame: Frame, sliding: Bool) -> [Outcome] {
        let before = present
        present = Set(frame.contacts.map(\.id))
        var outcomes: [Outcome] = []
        if var current = track {
            let others = frame.contacts.contains { $0.id != current.id }
            guard let contact = frame.contacts.first(where: { $0.id == current.id }) else {
                track = nil
                // A finger landing as this one leaves makes it something other than a tap.
                if current.reason == nil {
                    current.reason =
                        others ? "secondFinger" : sliding ? "slide"
                        : frame.keyPressed(since: current.down) ? "typing"
                        : frame.time - current.down > maximumMilliseconds ? "slow" : nil
                }
                return [outcome(current, at: frame.time, reason: current.reason)]
            }
            current.x = contact.x
            current.y = contact.y
            current.maxSize = max(current.maxSize, contact.size)
            if current.reason == nil {
                current.reason =
                    others ? "secondFinger" : sliding ? "slide" : frame.buttonDown ? "button"
                    : frame.keyPressed(since: current.down) ? "typing"
                    : contact.size > maximumContactSize ? "palm"
                    : movement(current) > maximumMovementMillimetres ? "moved"
                    : frame.time - current.down > maximumMilliseconds ? "slow" : nil
            }
            track = current
            for other in frame.contacts where other.id != current.id && !before.contains(other.id) && contains(other) {
                outcomes.append(rejected(other, frame, "busy"))
            }
            return outcomes
        }
        for contact in frame.contacts where !before.contains(contact.id) && contains(contact) {
            let reason: String? =
                !outcomes.isEmpty || frame.contacts.count != 1 ? "secondFinger"
                : frame.buttonDown ? "button" : contact.size > maximumContactSize ? "palm" : nil
            if let reason {
                outcomes.append(rejected(contact, frame, reason))
            } else {
                track = Track(
                    id: contact.id, down: frame.time, startX: contact.x, startY: contact.y, x: contact.x,
                    y: contact.y, sinceKey: frame.sinceKeyPress, maxSize: contact.size)
            }
        }
        return outcomes
    }

    private func rejected(_ contact: Contact, _ frame: Frame, _ reason: String) -> Outcome {
        Outcome(
            startX: contact.x, startY: contact.y, down: frame.time, time: frame.time, milliseconds: 0,
            movementMillimetres: 0, sinceKey: frame.sinceKeyPress, maxSize: contact.size, reason: reason)
    }
}
