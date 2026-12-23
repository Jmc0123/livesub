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

    init() {
        // A fresh file per launch keeps the log small.
        try? Data().write(to: fileURL)
        file = try? FileHandle(forWritingTo: fileURL)
    }

    func add(_ message: String) {
        let line = "\(formatter.string(from: Date())) \(message)"
        lines.append(line)
        if lines.count > 400 { lines.removeFirst(100) }
        try? file?.write(contentsOf: Data((line + "\n").utf8))
    }
}
