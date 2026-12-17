import CoreAudio
import CoreGraphics
import Foundation
import EdgewiseCore

/// A level Edgewise can change.
enum LevelTarget: Hashable, Sendable {
    case volume(AudioObjectID)
    case brightness(CGDirectDisplayID)
}

/// What the writer can be asked to put on an output.
enum LevelCommand: Sendable {
    /// Volume: sets the scalar (nil leaves it) and the mute switch; `muteFirst` mutes before the level changes so an
    /// old, possibly loud, level never plays for the moment between the calls.
    case volume(level: Double?, muted: Bool, muteFirst: Bool)
    /// Brightness: sets the level.
    case brightness(Double)
}

/// Writes volume and brightness off the caller's thread. Each target keeps only its newest command, so a slow audio
/// write never queues stale levels behind it and never drops another target's last value.
final class OutputWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "edgewise.output", qos: .userInteractive)
    private let lock = NSLock()
    private var pending: [LevelTarget: LevelCommand] = [:]
    private var draining = false
    private var muted: [AudioObjectID: Bool] = [:]
    private let audio: AudioOutput
    private let display: DisplayBrightness

    init(audio: AudioOutput, display: DisplayBrightness) {
        self.audio = audio
        self.display = display
    }

    /// Tells the writer the mute state a slide starts with, so it needs no read per write.
    func prime(_ target: LevelTarget, muted: Bool) {
        guard case .volume(let device) = target else { return }
        lock.withLock { self.muted[device] = muted }
    }

    func write(_ target: LevelTarget, _ command: LevelCommand) {
        switch command {
        case .volume(let level, let muted, _): audio.note(volume: level, muted: muted)
        case .brightness(let level): display.note(level: level)
        }
        let start = lock.withLock { () -> Bool in
            pending[target] = command
            guard !draining else { return false }
            draining = true
            return true
        }
        if start { queue.async { self.drain() } }
    }

    private func drain() {
        while true {
            let next = lock.withLock { () -> (LevelTarget, LevelCommand)? in
                guard let first = pending.first else {
                    draining = false
                    return nil
                }
                pending.removeValue(forKey: first.key)
                return (first.key, first.value)
            }
            guard let (target, command) = next else { return }
            switch (target, command) {
            case (.volume(let device), .volume(let level, let muted, let muteFirst)):
                if muteFirst { setMuted(device, muted) }
                if let level { AudioOutput.setVolume(device, level) }
                if !muteFirst { setMuted(device, muted) }
            case (.brightness(let display), .brightness(let value)):
                DisplayBrightness.setLevel(display, value)
            default:
                break
            }
        }
    }

    private func setMuted(_ device: AudioObjectID, _ value: Bool) {
        guard lock.withLock({ muted[device] }) != value else { return }
        AudioOutput.setMuted(device, value)
        lock.withLock { muted[device] = value }
    }
}

/// Glides each output towards the level the finger asks for on a 120 Hz timer: brightness on a critically damped
/// spring (omega 40), volume steps on a 40 ms ramp so a 5 % jump never clicks. The timer runs only while something moves, and
/// writes at most once per tick for each output.
final class OutputSmoother: @unchecked Sendable {
    private struct Item {
        var smoother: LevelSmoother
        /// False once the slide ended; the item goes when it has settled.
        var sliding: Bool
        /// The value last sent to the output.
        var written: Double
    }

    /// Changes smaller than this (a twentieth of a percent) are not written while the glide runs: the spring's
    /// long tail would otherwise make dozens of invisible writes. The settled value is always written.
    private static let minimumStep = 0.0005

    private let writer: OutputWriter
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "edgewise.smoother", qos: .userInteractive)
    private var items: [LevelTarget: Item] = [:]
    private var timer: DispatchSourceTimer?
    private var last: UInt64 = 0

    init(writer: OutputWriter) { self.writer = writer }

    static func mode(for target: LevelTarget) -> LevelSmoother.Mode {
        switch target {
        case .volume: .ramp(duration: 0.04)
        // 95 % there in about 120 ms: close behind the finger, still a glide rather than steps.
        case .brightness: .spring(omega: 40)
        }
    }

    private static func command(_ target: LevelTarget, _ value: Double) -> LevelCommand {
        switch target {
        // Reaching zero mutes like the volume keys do; any level above it unmutes.
        case .volume: .volume(level: value, muted: value < 0.001, muteFirst: false)
        case .brightness: .brightness(value)
        }
    }

    func begin(_ target: LevelTarget, value: Double, floor: Double) {
        lock.withLock {
            // A slide that starts while the last one still glides continues from where the output is; a settled
            // item is stale (the level may have changed since), so the fresh reading wins.
            let current = items[target].flatMap { $0.smoother.isSettled ? nil : $0.smoother.value } ?? value
            items[target] = Item(
                smoother: LevelSmoother(value: current, mode: Self.mode(for: target), range: min(floor, current)...1),
                sliding: true, written: current)
        }
    }

    func retarget(_ target: LevelTarget, _ level: Double) {
        lock.withLock { items[target]?.smoother.retarget(level) }
        startTimer()
    }

    func end(_ target: LevelTarget) {
        lock.withLock {
            guard let item = items[target] else { return }
            // The timer removes an item only while it runs; one that has already settled goes now.
            if item.smoother.isSettled {
                items.removeValue(forKey: target)
            } else {
                items[target]?.sliding = false
            }
        }
    }

    /// Where the output is heading while it glides, so a key held down steps from the target, not from a level
    /// still on its way there.
    func target(for target: LevelTarget) -> Double? {
        lock.withLock { items[target].flatMap { $0.smoother.isSettled ? nil : $0.smoother.target } }
    }

    /// True while a slide drives this output.
    func isSliding(_ target: LevelTarget) -> Bool {
        lock.withLock { items[target]?.sliding == true }
    }

    /// Stops gliding at once. A write the timer issued before this goes out ahead of the caller's next write.
    func cancel(_ target: LevelTarget) {
        lock.withLock { _ = items.removeValue(forKey: target) }
    }

    private func startTimer() {
        lock.withLock {
            guard timer == nil else { return }
            last = DispatchTime.now().uptimeNanoseconds
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: 1.0 / 120, leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            self.timer = timer
        }
    }

    private func tick() {
        lock.withLock {
            let now = DispatchTime.now().uptimeNanoseconds
            let dt = min(max(Double(now &- last) / 1e9, 0.001), 0.05)
            last = now
            for (target, var item) in items {
                guard !item.smoother.isSettled else {
                    if !item.sliding { items.removeValue(forKey: target) }
                    continue
                }
                let value = item.smoother.advance(by: dt)
                // Writes happen under the lock, so a cancel can never be overtaken by a write issued after it.
                if value != item.written, abs(value - item.written) >= Self.minimumStep || item.smoother.isSettled {
                    item.written = value
                    writer.write(target, Self.command(target, value))
                }
                items[target] = item
            }
            if items.values.allSatisfy({ $0.smoother.isSettled }) {
                timer?.cancel()
                timer = nil
            }
        }
    }
}
