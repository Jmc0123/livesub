import Foundation
import UserNotifications

/// Tells the user when another app's Picture in Picture window has replaced the captions.
@MainActor
final class CaptionAlerts: NSObject, UNUserNotificationCenterDelegate {
    var onTap: (() -> Void)?

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    func windowClosed() {
        let content = UNMutableNotificationContent()
        content.title = "字幕小窗被关掉了"
        content.body = "可能是其他视频开了小窗。点这里重新打开字幕。"
        // A fixed identifier replaces the previous alert instead of piling up.
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "window-closed", content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in self.onTap?() }
        completionHandler()
    }
}
