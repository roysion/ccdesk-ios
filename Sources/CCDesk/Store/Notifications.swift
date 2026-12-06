import Foundation
import UserNotifications

struct PluginInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let enabled: Bool
    let detail: String?

    init?(_ value: JSONValue?) {
        guard let value, let id = value.text("id") else { return nil }
        self.id = id
        self.name = value.text("name") ?? id
        self.enabled = value.bool("enabled") ?? false
        self.detail = value.text("description") ?? value.text("summary")
    }
}

struct UsageDay: Identifiable {
    let id = UUID()
    let at: String
    let tokens: Double
    let cost: Double
    let requests: Int
}

struct UsageReport {
    var rows: [JSONValue] = []
    var days: [UsageDay] = []
    var totalTokens: Double = 0
    var totalCost: Double = 0
    var totalRequests: Int = 0
    var models: [String] = []

    init(_ value: JSONValue) {
        totalTokens = (value["totals"]?["inputTokens"]?.number ?? 0)
            + (value["totals"]?["outputTokens"]?.number ?? 0)
            + (value["totals"]?["cacheReadTokens"]?.number ?? 0)
            + (value["totals"]?["cacheCreationTokens"]?.number ?? 0)
        totalCost = value["totals"]?["costUsd"]?.number ?? 0
        totalRequests = value["totals"]?["requests"]?.integer ?? 0
        models = (value.list("models") ?? []).compactMap { $0.string }
        rows = value.list("rows") ?? []
        days = (value.list("series") ?? []).compactMap { item in
            guard let at = item.text("at") else { return nil }
            return UsageDay(
                at: at,
                tokens: (item.double("inputTokens") ?? 0) + (item.double("outputTokens") ?? 0)
                    + (item.double("cacheReadTokens") ?? 0) + (item.double("cacheCreationTokens") ?? 0),
                cost: item.double("costUsd") ?? 0,
                requests: item.int("requests") ?? 0
            )
        }
    }
}

/// 通知上的动作：允许 / 拒绝。点完先记下，回到 App 立刻生效。
@MainActor
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationRouter()

    struct PendingAnswer {
        let sessionId: String
        let runId: String
        let approvalId: String
        let allowed: Bool
    }

    var pending: PendingAnswer?

    func configure() {
        let allow = UNNotificationAction(identifier: "ccdesk.allow", title: "允许", options: [])
        let deny = UNNotificationAction(identifier: "ccdesk.deny", title: "拒绝", options: .destructive)
        var actions: [UNNotificationAction] = []
        actions.append(allow)
        actions.append(deny)
        let category = UNNotificationCategory(identifier: "ccdesk.approval",
                                              actions: actions,
                                              intentIdentifiers: [])
        var categories: Set<UNNotificationCategory> = []
        categories.insert(category)
        let centre = UNUserNotificationCenter.current()
        centre.setNotificationCategories(categories)
        centre.delegate = self
    }

    func request(_ session: SessionInfo, run: RunRef, approvalId: String, question: Bool) {
        let content = UNMutableNotificationContent()
        let title: String = session.title
        content.title = title
        if question {
            content.body = "Claude 在等你回答"
        } else {
            content.body = "Claude 在等你审批"
        }
        content.categoryIdentifier = "ccdesk.approval"
        var info: [String: String] = [:]
        info["sessionId"] = session.id
        info["runId"] = run.id
        info["approvalId"] = approvalId
        content.userInfo = info
        let identifier: String = "approval-" + approvalId
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let allowed = response.actionIdentifier == "ccdesk.allow"
        let denied = response.actionIdentifier == "ccdesk.deny"
        if (allowed || denied),
           let sessionId = info["sessionId"] as? String,
           let runId = info["runId"] as? String,
           let approvalId = info["approvalId"] as? String {
            Task { @MainActor in
                NotificationRouter.shared.pending = PendingAnswer(
                    sessionId: sessionId, runId: runId, approvalId: approvalId, allowed: allowed
                )
            }
        }
        completionHandler()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
