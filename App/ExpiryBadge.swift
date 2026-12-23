import CaptionCore
import SwiftUI

/// Shows how long this sideloaded copy keeps working. The number jumping back to 7 proves that a refresh worked.
struct ExpiryBadge: View {
    @State private var showingDetails = false

    /// Read once: a refresh reinstalls the app, so it always starts again with the new file.
    private static let info: SigningInfo? = {
        if let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
           let data = try? Data(contentsOf: url) {
            return SigningInfo(profile: data)
        }
        #if DEBUG
        // Simulator builds are not signed. Sample dates keep the badge visible in the smoke test screenshot.
        return SigningInfo(signed: .now, expires: .now + 7 * 86_400)
        #else
        return nil
        #endif
    }()

    static var isAvailable: Bool { info != nil }

    var body: some View {
        if let info = Self.info {
            TimelineView(.everyMinute) { _ in
                // Not the timeline's date: that is the start of the minute, which can be before the signing and show 8.
                let days = info.daysLeft(at: .now)
                Button("还剩 \(days) 天") { showingDetails = true }
                    .foregroundStyle(days <= 2 ? Color.orange : Color.primary)
            }
            .alert("LiveSub 有效期", isPresented: $showingDetails) {
                Button("好") {}
            } message: {
                Text("上次安装或续期：\(Self.format(info.signed))\n到期：\(Self.format(info.expires))\n\n续期成功后，这两个时间都会更新。")
            }
        }
    }

    private static func format(_ date: Date) -> String {
        date.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "zh-Hans")))
    }
}
