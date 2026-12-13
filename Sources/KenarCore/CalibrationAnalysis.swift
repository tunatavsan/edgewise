import Foundation

/// What the user was asked to do while a stretch of frames was recorded.
public enum CalibrationTask: String, Codable, Sendable, CaseIterable {
    case slideRight, slideLeft, fine, tap, click, drag, typing, twoFinger

    /// Slides should activate; everything else should not.
    public var shouldActivate: Bool {
        switch self {
        case .slideRight, .slideLeft, .fine: true
        default: false
        }
    }
}

public struct CalibrationRecording: Sendable {
    public var task: CalibrationTask
    public var frames: [Frame]
    /// Times (ms) of key presses while typing, for the typing rhythm.
    public var keyPresses: [Double]

    public init(task: CalibrationTask, frames: [Frame], keyPresses: [Double] = []) {
        self.task = task
        self.frames = frames
        self.keyPresses = keyPresses
    }
}

public struct CalibrationScore: Sendable, Equatable {
    /// Deliberate slides that activated, out of all deliberate slides.
    public var slidesCaught: Int
    public var slides: Int
    /// Other touches that activated, out of all other touches.
    public var falseStarts: Int
    public var others: Int
}

public struct CalibrationResult: Sendable {
    public var thresholds: GestureThresholds
    public var score: CalibrationScore
    public var defaultScore: CalibrationScore
    /// Contact sizes seen during slides and during typing, for the explanation shown to the user.
    public var fingerSize: Double
    public var palmSize: Double?
    public var typingGap: Double?
}

/// Derives personal thresholds from a calibration session and scores them by replaying every recorded touch through
/// the recognizer.
public enum CalibrationAnalysis {
    /// Splits recorded frames into single touch-down-to-lift-off sequences.
    public static func touches(in frames: [Frame]) -> [[Frame]] {
        var sequences: [[Frame]] = []
        var current: [Frame] = []
        for frame in frames {
            if frame.contacts.isEmpty {
                if !current.isEmpty {
                    current.append(frame)
                    sequences.append(current)
                    current = []
                }
            } else {
                current.append(frame)
            }
        }
        if !current.isEmpty { sequences.append(current) }
        return sequences
    }

    public static func score(_ recordings: [CalibrationRecording], thresholds: GestureThresholds, surface: Surface)
        -> CalibrationScore
    {
        var score = CalibrationScore(slidesCaught: 0, slides: 0, falseStarts: 0, others: 0)
        for recording in recordings {
            for sequence in touches(in: recording.frames) {
                let startsOnEdge = sequence.first?.contacts.first.map { contact in
                    contact.x < thresholds.band || contact.x > 1 - thresholds.band
                } ?? false
                var recognizer = EdgeRecognizer(thresholds: thresholds, surface: surface)
                var activated = false
                var reverted = false
                for frame in sequence {
                    for event in recognizer.feed(frame) {
                        if case .began = event { activated = true }
                        if case .cancelled(_, true) = event { reverted = true }
                    }
                }
                let counted = activated && !reverted
                if recording.task.shouldActivate {
                    // Only touches that start on an edge and move are the slides the user made on purpose.
                    guard startsOnEdge, travel(sequence) * surface.heightMillimetres >= 1.0 else { continue }
                    score.slides += 1
                    if counted { score.slidesCaught += 1 }
                } else {
                    score.others += 1
                    if counted { score.falseStarts += 1 }
                }
            }
        }
        return score
    }

    public static func analyse(_ recordings: [CalibrationRecording], surface: Surface) -> CalibrationResult {
        let defaults = GestureThresholds()
        var thresholds = defaults

        let slideSizes = recordings.filter { $0.task.shouldActivate }
            .flatMap { $0.frames.flatMap { $0.contacts.map(\.size) } }.sorted()
        let typingSizes = recordings.filter { $0.task == .typing }
            .flatMap { $0.frames.flatMap { $0.contacts.map(\.size) } }.sorted()
        let fingerSize = percentile(slideSizes, 0.98) ?? defaults.maxContactSize
        var palmSize: Double?
        if let palm = percentile(typingSizes, 0.75), palm > fingerSize {
            palmSize = palm
            thresholds.maxContactSize = clamp((fingerSize + palm) / 2, 0.9, 1.6)
        } else {
            thresholds.maxContactSize = clamp(fingerSize * 1.15, 0.9, 1.6)
        }

        let presses = recordings.filter { $0.task == .typing }.flatMap(\.keyPresses).sorted()
        let gaps = zip(presses, presses.dropFirst()).map { $1 - $0 }.filter { $0 < 3000 }.sorted()
        let typingGap = percentile(gaps, 0.98)
        if let typingGap {
            thresholds.keyQuietMilliseconds = clamp(typingGap + 120, 500, 1500)
        }

        // Keep whichever of the personal and the default thresholds scores better on this user's own touches.
        let personal = score(recordings, thresholds: thresholds, surface: surface)
        let standard = score(recordings, thresholds: defaults, surface: surface)
        let chosen = rank(personal) >= rank(standard) ? thresholds : defaults
        return CalibrationResult(
            thresholds: chosen, score: chosen == thresholds ? personal : standard, defaultScore: standard,
            fingerSize: fingerSize, palmSize: palmSize, typingGap: typingGap)
    }

    /// False starts weigh three times a missed slide: an accidental change is worse than a slide that needs a retry.
    private static func rank(_ score: CalibrationScore) -> Int {
        score.slidesCaught - 3 * score.falseStarts
    }

    private static func travel(_ sequence: [Frame]) -> Double {
        guard let id = sequence.first?.contacts.first?.id else { return 0 }
        let ys = sequence.compactMap { $0.contacts.first(where: { $0.id == id })?.y }
        guard let low = ys.min(), let high = ys.max() else { return 0 }
        return high - low
    }

    static func percentile(_ sorted: [Double], _ p: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        return sorted[min(Int((Double(sorted.count - 1) * p).rounded()), sorted.count - 1)]
    }

    private static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        min(max(value, low), high)
    }
}
