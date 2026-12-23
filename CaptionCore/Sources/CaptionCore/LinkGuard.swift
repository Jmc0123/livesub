import Foundation

/// Limits how fast something may happen. Time is passed in so tests do not need to sleep.
public struct TokenBucket: Sendable {
    private let capacity: Double
    private let refillPerSecond: Double
    private var level: Double
    private var updated: TimeInterval?

    public init(capacity: Double, refillPerSecond: Double) {
        self.capacity = capacity
        self.refillPerSecond = refillPerSecond
        level = capacity
    }

    /// Takes one token, or returns false when none is left.
    public mutating func take(now: TimeInterval) -> Bool {
        refill(now)
        guard level >= 1 else { return false }
        level -= 1
        return true
    }

    /// Always takes `cost`, and returns how long to wait before doing more.
    /// The debt is limited, so one flood cannot block later honest traffic for long.
    public mutating func spend(_ cost: Double, now: TimeInterval, maxWait: TimeInterval) -> TimeInterval {
        refill(now)
        level = max(level - cost, -maxWait * refillPerSecond)
        return level >= 0 ? 0 : -level / refillPerSecond
    }

    private mutating func refill(_ now: TimeInterval) {
        if let updated { level = min(capacity, level + max(0, now - updated) * refillPerSecond) }
        updated = now
    }
}

public enum LogText {
    /// Makes text from another process safe for one log line. Without this, a line break in it could fake a
    /// whole entry, and invisible direction marks could change how the line reads.
    public static func singleLine(_ text: String, maxLength: Int = 400) -> String {
        let unsafe = CharacterSet.controlCharacters.union(.newlines)
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars.prefix(maxLength) {
            result.append(unsafe.contains(scalar) ? " " : scalar)
        }
        return String(result)
    }
}
