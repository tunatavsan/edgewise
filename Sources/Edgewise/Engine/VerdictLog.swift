import Foundation
import EdgewiseCore
import os

/// One line of `touches.jsonl`: a verdict and when it was reached.
struct LoggedVerdict: Codable, Sendable, Equatable {
    var at: Date
    var verdict: GestureVerdict
}

/// The touch log: every verdict as one JSON line in `~/Library/Logs/Edgewise/touches.jsonl`, moved to `touches.1.jsonl`
/// once it passes 5 MB. Written on its own utility queue, so a slow disk never holds up a frame.
final class VerdictLog: Sendable {
    static let directory = URL.libraryDirectory.appending(path: "Logs/Edgewise", directoryHint: .isDirectory)
    static let file = directory.appending(path: "touches.jsonl")
    static let previousFile = directory.appending(path: "touches.1.jsonl")
    static let rotateBytes = 5 * 1024 * 1024

    private static let log = Logger(subsystem: "com.tavsan.edgewise", category: "engine")
    private let queue = DispatchQueue(label: "edgewise.verdicts", qos: .utility)

    func append(_ verdicts: [GestureVerdict], at date: Date = Date()) {
        guard !verdicts.isEmpty else { return }
        queue.async { Self.write(verdicts, at: date) }
    }

    private static func write(_ verdicts: [GestureVerdict], at date: Date) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = Data()
        for verdict in verdicts {
            // JSON has no infinity or NaN; a number that is not finite is left out rather than losing the line.
            var clean = verdict
            clean.numbers = verdict.numbers.filter { $0.value.isFinite }
            guard clean.time.isFinite, let line = try? encoder.encode(LoggedVerdict(at: date, verdict: clean)) else {
                continue
            }
            data.append(line)
            data.append(0x0A)
        }
        guard !data.isEmpty else { return }
        let files = FileManager.default
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            if let size = (try? files.attributesOfItem(atPath: file.path))?[.size] as? Int, size > rotateBytes {
                try? files.removeItem(at: previousFile)
                try files.moveItem(at: file, to: previousFile)
            }
            if !files.fileExists(atPath: file.path) { files.createFile(atPath: file.path, contents: nil) }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch {
            log.error("touch log not written: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The verdicts logged since `date`, oldest first, from both files, and how many lines did not read as a verdict
    /// (Edgewise 1 wrote another shape into the same file).
    static func read(since date: Date) -> (records: [LoggedVerdict], skipped: Int) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var records: [LoggedVerdict] = []
        var skipped = 0
        for url in [previousFile, file] {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
                guard let record = try? decoder.decode(LoggedVerdict.self, from: Data(line.utf8)) else {
                    skipped += 1
                    continue
                }
                if record.at >= date { records.append(record) }
            }
        }
        records.sort { $0.at < $1.at }
        return (records, skipped)
    }
}
