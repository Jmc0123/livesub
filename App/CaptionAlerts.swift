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

    func windowClosed(_ ui: AppLanguage) {
        let content = UNMutableNotificationContent()
        content.title = ui("字幕小窗被关掉了", "The caption window was closed")
        content.body = ui(
            "可能是其他视频开了小窗。点这里重新打开字幕。",
            "Another video probably opened its own small window. Tap here to bring the captions back.")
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
