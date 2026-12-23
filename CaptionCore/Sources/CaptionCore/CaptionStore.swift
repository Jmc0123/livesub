import Foundation

/// One phrase: English source plus its (possibly slightly older) Chinese translation.
public struct CaptionSegment: Equatable, Identifiable, Sendable {
    public let id: Int
    public internal(set) var source: String
    public internal(set) var translation: String = ""
    public internal(set) var isFinal: Bool = false
    /// Increases on every source change, so late translations can be recognised as stale.
    public internal(set) var revision: Int = 1
    public internal(set) var translatedRevision: Int = 0
}

/// Holds the most recent phrases. The recogniser rewrites the live phrase until it is final.
public struct CaptionStore: Sendable {
    public private(set) var segments: [CaptionSegment] = []
    private var nextID = 0
    private let capacity: Int

    public init(capacity: Int = 6) {
        self.capacity = max(1, capacity)
    }

    /// Applies a recogniser result. Returns the segment that needs translating, or nil if nothing changed.
    @discardableResult
    public mutating func apply(text rawText: String, isFinal: Bool) -> CaptionSegment? {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasLive = segments.last.map { !$0.isFinal } ?? false

        if text.isEmpty {
            // An empty final result means the tentative phrase turned out to be nothing.
            if isFinal && hasLive { segments.removeLast() }
            return nil
        }

        if hasLive {
            let i = segments.count - 1
            let textChanged = segments[i].source != text
            guard textChanged || isFinal else { return nil }
            segments[i].isFinal = isFinal
            if textChanged {
                segments[i].source = text
                segments[i].revision += 1
            }
            return segments[i]
        }

        var segment = CaptionSegment(id: nextID, source: text)
        segment.isFinal = isFinal
        nextID += 1
        segments.append(segment)
        if segments.count > capacity { segments.removeFirst(segments.count - capacity) }
        return segment
    }

    /// Returns false when the translation is stale or its segment has already scrolled away.
    @discardableResult
    public mutating func applyTranslation(id: Int, revision: Int, text: String) -> Bool {
        guard let i = segments.firstIndex(where: { $0.id == id }),
              revision > segments[i].translatedRevision else { return false }
        segments[i].translation = text
        segments[i].translatedRevision = revision
        return true
    }

    public mutating func clear() {
        segments.removeAll()
    }

    /// Chinese phrases are joined with an empty separator, English ones with a space.
    public func recentSource(_ count: Int, separator: String = " ") -> String {
        segments.suffix(count).map(\.source).joined(separator: separator)
    }

    public func recentTranslation(_ count: Int, separator: String = " ") -> String {
        segments.suffix(count).map(\.translation).filter { !$0.isEmpty }.joined(separator: separator)
    }
}
