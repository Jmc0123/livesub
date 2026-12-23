import Foundation

/// Maps a position in the recogniser's audio timeline back to the moment it was captured.
/// The two drift apart whenever the source app goes quiet, so only the newest pair is kept.
public struct StreamClock: Sendable {
    public private(set) var streamSeconds: Double = 0
    private var captureUptime: Double?

    public init() {}

    /// Call after feeding audio. Pass nil for synthetic silence.
    public mutating func advance(seconds: Double, capturedAt uptime: Double?) {
        streamSeconds += seconds
        if let uptime {
            captureUptime = uptime
        } else if let captureUptime {
            self.captureUptime = captureUptime + seconds
        }
    }

    public func latency(ofStreamTime time: Double, now: Double) -> Double? {
        guard let captureUptime, time.isFinite else { return nil }
        return now - (captureUptime - (streamSeconds - time))
    }
}
