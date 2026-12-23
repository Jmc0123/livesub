import CaptionCore
import Foundation
import Observation

/// There is no Mac or Xcode console in this project, so this log is the main debugging tool.
/// It records events and timings only. Caption text is never written to it.
@MainActor
@Observable
final class DebugLog {
    private(set) var lines: [String] = []
    let fileURL = URL.documentsDirectory.appending(path: "livesub-log.txt")

    @ObservationIgnored private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()
    @ObservationIgnored private var file: FileHandle?
    @ObservationIgnored private var fileSize = 0
    @ObservationIgnored private var linkBudget = TokenBucket(capacity: 30, refillPerSecond: 1)
    @ObservationIgnored private var skipped = 0
    private static let maxFileSize = 1_000_000

    init() {
        // A fresh file per launch keeps the log small.
        try? Data().write(to: fileURL)
        file = try? FileHandle(forWritingTo: fileURL)
    }

    func add(_ message: String) {
        let line = "\(formatter.string(from: Date())) \(message)"
        lines.append(line)
        if lines.count > 400 { lines.removeFirst(100) }
        write(line)
    }

    /// For anything caused by the loopback link, which other apps can reach. Such text is kept to one line
    /// and to a limited rate, so it can neither fake entries nor push the real ones out.
    func addFromLink(_ message: String) {
        guard linkBudget.take(now: ProcessInfo.processInfo.systemUptime) else {
            skipped += 1
            return
        }
        add(LogText.singleLine(message) + (skipped > 0 ? " (\(skipped) link messages skipped before this)" : ""))
        skipped = 0
    }

    private func write(_ line: String) {
        var data = Data((line + "\n").utf8)
        if fileSize + data.count > Self.maxFileSize {
            // Start again with the recent lines, which already include this one.
            try? file?.truncate(atOffset: 0)
            fileSize = 0
            data = Data((lines.joined(separator: "\n") + "\n").utf8)
        }
        try? file?.write(contentsOf: data)
        fileSize += data.count
    }
}
