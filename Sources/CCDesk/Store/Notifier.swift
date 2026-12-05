import Foundation
import UserNotifications

/// 本地提醒：会话在别的电脑上跑到等你处理时，锁屏上能看见。
enum Notifier {
    private static var authorised = false

    @MainActor
    static func prepareIfNeeded(_ wanted: Bool) {
        guard wanted else { return }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else {
                Task { @MainActor in authorised = settings.authorizationStatus == .authorized }
                return
            }
            UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
                    Task { @MainActor in authorised = granted }
                }
        }
    }

    static func post(title: String, body: String, identifier: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }
}
