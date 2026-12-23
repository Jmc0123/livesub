import Foundation

public struct TranslationRequest: Equatable, Sendable {
    public let segmentID: Int
    public let revision: Int
    public let text: String
    public let isFinal: Bool

    public init(segmentID: Int, revision: Int, text: String, isFinal: Bool) {
        self.segmentID = segmentID
        self.revision = revision
        self.text = text
        self.isFinal = isFinal
    }
}

/// Decides what to translate next. Only one request runs at a time.
/// - Finished phrases go first and are not throttled.
/// - The live phrase is translated at most once per `liveInterval`, always using its newest text.
///   One translation takes about 0.1 s on an A14 iPad, so 0.4 s keeps up without wasting battery.
/// Time is passed in so tests do not need to sleep.
public struct TranslationScheduler: Sendable {
    public var liveInterval: TimeInterval
    private let maxPendingFinals: Int
    private var finals: [TranslationRequest] = []
    private var live: TranslationRequest?
    private var lastLiveStart: TimeInterval = -.infinity
    private var busy = false

    public init(liveInterval: TimeInterval = 0.4, maxPendingFinals: Int = 3) {
        self.liveInterval = liveInterval
        self.maxPendingFinals = max(1, maxPendingFinals)
    }

    public mutating func submit(_ request: TranslationRequest) {
        if request.isFinal {
            if live?.segmentID == request.segmentID { live = nil }
            finals.append(request)
            // If translation falls behind, old phrases have scrolled away: skip them to catch up.
            if finals.count > maxPendingFinals { finals.removeFirst(finals.count - maxPendingFinals) }
        } else {
            live = request
        }
    }

    /// Returns the next request to run now, or nil. Call `finish()` when it completes.
    public mutating func next(now: TimeInterval) -> TranslationRequest? {
        guard !busy else { return nil }
        if !finals.isEmpty {
            busy = true
            return finals.removeFirst()
        }
        guard let request = live, now - lastLiveStart >= liveInterval else { return nil }
        live = nil
        lastLiveStart = now
        busy = true
        return request
    }

    public mutating func finish() {
        busy = false
    }

    public mutating func reset() {
        finals.removeAll()
        live = nil
        busy = false
        lastLiveStart = -.infinity
    }
}
