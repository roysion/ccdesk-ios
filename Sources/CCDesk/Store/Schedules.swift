import Foundation

/// 本地定时任务：到点把一段话发进某个会话。
/// 服务端没有定时命令，桌面端也是客户端自己掐时间，这里照做；
/// App 没在前台时会错过，下次回前台补一次。
struct Schedule: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var sessionId: String
    var sessionTitle: String
    var prompt: String
    var hour: Int
    var minute: Int
    var weekdays: [Int]?      // 1=周日 … 7=周六；nil 表示每天
    var enabled: Bool = true
    var lastFired: Date?

    var timeText: String { String(format: "%02d:%02d", hour, minute) }

    var weekdayText: String {
        guard let weekdays, !weekdays.isEmpty else { return "每天" }
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        return weekdays.sorted().map { names[max(0, min(6, $0 - 1))] }.joined(separator: "")
            .isEmpty ? "每天" : "周" + weekdays.sorted().map { names[max(0, min(6, $0 - 1))] }.joined()
    }

    /// 下一次该发的时间。
    func nextFire(after now: Date = Date()) -> Date? {
        let calendar = Calendar.current
        var cursor = calendar.startOfDay(for: now)
        for offset in 0...8 {
            let day = calendar.date(byAdding: .day, value: offset, to: cursor) ?? cursor
            let weekday = calendar.component(.weekday, from: day)
            if let weekdays, !weekdays.isEmpty, !weekdays.contains(weekday) { continue }
            var parts = calendar.dateComponents([.year, .month, .day], from: day)
            parts.hour = hour
            parts.minute = minute
            cursor = day
            guard let fire = calendar.date(from: parts) else { continue }
            if fire > now { return fire }
        }
        return nil
    }
}

@MainActor
final class Schedules: ObservableObject {
    @Published private(set) var items: [Schedule] = []
    private static let key = "ccdesk.schedules"

    init() { load() }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Schedules.key),
              let decoded = try? JSONDecoder().decode([Schedule].self, from: data)
        else { return }
        items = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(data, forKey: Schedules.key)
    }

    func add(_ schedule: Schedule) {
        items.append(schedule)
        persist()
    }

    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        persist()
    }

    func setEnabled(_ id: UUID, _ enabled: Bool) {
        if let index = items.firstIndex(where: { $0.id == id }) {
            items[index].enabled = enabled
            persist()
        }
    }

    func markFired(_ id: UUID, at date: Date) {
        if let index = items.firstIndex(where: { $0.id == id }) {
            items[index].lastFired = date
            persist()
        }
    }

    private var timerTask: Task<Void, Never>?

    /// 每 20 秒看一次有没有到点的（只在前台有意义）。
    func startTimer(_ fire: @escaping () -> Void) {
        guard timerTask == nil else { return }
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard let self else { return }
                if !self.items.isEmpty { fire() }
            }
        }
    }

    func stopTimer() {
        timerTask?.cancel()
        timerTask = nil
    }

    /// 现在该发的任务（最多补 30 分钟内错过的那一次）。
    func due(now: Date = Date()) -> [Schedule] {
        items.filter { schedule in
            guard schedule.enabled, let fire = schedule.nextFire(after: now.addingTimeInterval(-1800)) else {
                return false
            }
            if let last = schedule.lastFired, last >= fire { return false }
            return fire <= now
        }
    }
}
