import Foundation

/// When this copy of the app was signed and when iOS will stop opening it.
/// Sideloaded apps carry both dates in `embedded.mobileprovision`: a signed container around a plain XML plist.
public struct SigningInfo: Equatable, Sendable {
    public let signed: Date
    public let expires: Date

    public init(signed: Date, expires: Date) {
        self.signed = signed
        self.expires = expires
    }

    public init?(profile: Data) {
        guard let start = profile.range(of: Data("<?xml".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                from: profile.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any],
              let signed = plist["CreationDate"] as? Date,
              let expires = plist["ExpirationDate"] as? Date else { return nil }
        self.init(signed: signed, expires: expires)
    }

    /// Rounded up, so a freshly signed app shows 7 and the last day shows 1.
    public func daysLeft(at now: Date) -> Int {
        max(0, Int((expires.timeIntervalSince(now) / 86_400).rounded(.up)))
    }
}
