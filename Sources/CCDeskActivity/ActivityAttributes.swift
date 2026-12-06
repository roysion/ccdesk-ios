import ActivityKit
import Foundation

/// 一条正在跑的会话，显示在锁屏和灵动岛上。
struct RunActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var title: String
        var status: String
        var detail: String
        var waiting: Bool
    }

    public var sessionId: String
}

#if canImport(UIKit)
enum RunActivity {
    static func sync(sessionId: String, title: String, status: String, detail: String, waiting: Bool, running: Bool) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = RunActivityAttributes.ContentState(
            title: title, status: status, detail: detail, waiting: waiting
        )
        let existing = Activity<RunActivityAttributes>.activities.first {
            $0.attributes.sessionId == sessionId
        }
        if !running {
            if let existing {
                Task { await existing.end(nil, dismissalPolicy: .immediate) }
            }
            return
        }
        if let existing {
            Task { await existing.update(ActivityContent(state: state, staleDate: nil)) }
            return
        }
        _ = try? Activity<RunActivityAttributes>.request(
            attributes: RunActivityAttributes(sessionId: sessionId),
            content: ActivityContent(state: state, staleDate: nil),
            pushType: nil
        )
    }

    static func endAll() {
        for activity in Activity<RunActivityAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }
}
#endif
