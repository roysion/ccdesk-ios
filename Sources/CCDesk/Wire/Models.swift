import Foundation

struct DeviceRef: Identifiable, Hashable {
    let id: String
    let name: String
    let platform: String?

    init?(_ value: JSONValue?) {
        guard let value, let id = value.text("id"), let name = value.text("name") else { return nil }
        self.id = id
        self.name = name
        self.platform = value.text("platform")
    }
}

struct RunRef: Hashable {
    let id: String
    let status: String
    let connectionId: String
    let surface: String?
    let waiting: String?
    let activity: String?

    init?(_ value: JSONValue?) {
        guard let value, let id = value.text("id"), let status = value.text("status") else { return nil }
        self.id = id
        self.status = status
        self.connectionId = value.text("connectionId") ?? ""
        self.surface = value.text("surface")
        self.waiting = value.text("waiting")
        self.activity = value.text("activity")
    }

    var isAtWork: Bool {
        if surface == "terminal" { return activity == "working" || activity == "waiting" }
        return status != "completed" && status != "cancelled" && status != "failed"
    }
}

struct SessionInfo: Identifiable, Hashable {
    let id: String
    var title: String
    var autoTitle: Bool
    var projectPath: String
    var device: DeviceRef?
    var permissionMode: String
    var modeBeforePlan: String?
    var model: String?
    var effort: String?
    var muted: Bool
    var createdAt: String
    var updatedAt: String
    var activeRun: RunRef?

    init?(_ value: JSONValue?) {
        guard let value, let id = value.text("id"), let projectPath = value.text("projectPath") else { return nil }
        self.id = id
        self.title = value.text("title") ?? Phrases.key("session:empty.title")
        self.autoTitle = value.bool("autoTitle") ?? false
        self.projectPath = projectPath
        self.device = DeviceRef(value["device"])
        self.permissionMode = value.text("permissionMode") ?? "auto"
        self.modeBeforePlan = value.text("modeBeforePlan")
        self.model = value["model"]?.string
        self.effort = value["effort"]?.string
        self.muted = value.bool("muted") ?? false
        self.createdAt = value.text("createdAt") ?? ""
        self.updatedAt = value.text("updatedAt") ?? ""
        self.activeRun = RunRef(value["activeRun"])
    }
}

struct ProjectInfo: Identifiable, Hashable {
    let device: DeviceRef
    let path: String
    var name: String?
    let root: String

    init?(_ value: JSONValue?) {
        guard let value, let device = DeviceRef(value["device"]), let path = value.text("path") else {
            return nil
        }
        self.device = device
        self.path = path
        self.name = value.text("name")
        self.root = value.text("root") ?? ""
    }

    var id: String { "\(device.id)|\(path)" }
    var displayName: String { name ?? (path as NSString).lastPathComponent }
}

struct DeviceInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let platform: String?
    let ready: Bool
    let isServer: Bool

    init?(_ value: JSONValue?) {
        guard let value, let id = value.text("id"), let name = value.text("name") else { return nil }
        self.id = id
        self.name = name
        self.platform = value.text("platform")
        self.ready = value.bool("ready") ?? false
        self.isServer = value.bool("server") ?? false
    }
}

struct SessionStats {
    var turns: Int = 0
    var requests: Int = 0
    var inputTokens: Double = 0
    var outputTokens: Double = 0
    var cacheReadTokens: Double = 0
    var cacheCreationTokens: Double = 0
    var modelMs: Double = 0
    var ttftMs: Double?
    var outputPerSecond: Double?
    var costUsd: Double = 0
    var firstRecordAt: String?

    init(_ value: JSONValue) {
        turns = value.int("turns") ?? 0
        requests = value.int("requests") ?? 0
        inputTokens = value.double("inputTokens") ?? 0
        outputTokens = value.double("outputTokens") ?? 0
        cacheReadTokens = value.double("cacheReadTokens") ?? 0
        cacheCreationTokens = value.double("cacheCreationTokens") ?? 0
        modelMs = value.double("modelMs") ?? 0
        ttftMs = value.double("ttftMs")
        outputPerSecond = value.double("outputPerSecond")
        costUsd = value.double("costUsd") ?? 0
        firstRecordAt = value.text("firstRecordAt")
    }

    var totalTokens: Double { inputTokens + outputTokens }
}

struct TaskRef: Identifiable, Hashable {
    let id: String
    let kind: String
    let description: String
}

struct ModelOption: Identifiable, Hashable {
    let value: String
    let name: String
    var id: String { value }
}

struct RateWindow: Identifiable, Hashable {
    let name: String
    let utilization: Double?
    let resetsAt: String?

    var id: String { name }

    init?(_ value: JSONValue?) {
        guard let value, let name = value.text("name") else { return nil }
        self.name = name
        self.utilization = value["utilization"]?.number
        self.resetsAt = value["resetsAt"]?.string
    }
}

struct QuotaInfo: Hashable {
    let available: Bool
    let windows: [RateWindow]
    let measuredAt: String?
    let error: String?

    init(_ value: JSONValue?) {
        let limits = value?["rateLimits"]
        self.available = limits?.bool("available") ?? false
        self.windows = (limits?.list("windows") ?? []).compactMap { RateWindow($0) }
        self.measuredAt = limits?.text("measuredAt")
        self.error = value?["error"]?.asText
    }

    static let empty = QuotaInfo(nil)

    /// 5 小时与每周两个窗口，按桌面端的取法。
    var headline: [QuotaHeadline] {
        var rows: [QuotaHeadline] = []
        if let five = windows.first(where: { $0.name == "five_hour" }), let used = five.utilization {
            rows.append(QuotaHeadline(id: "five", label: Phrases.key("account:quota.short.hour"),
                                      percent: Int(used.rounded()), resetsAt: five.resetsAt))
        }
        let weeklies = windows.filter {
            $0.name == "seven_day" || $0.name.hasPrefix("seven_day:") || $0.name.hasPrefix("seven_day_")
        }
        if let best = weeklies.max(by: { ($0.utilization ?? -1) < ($1.utilization ?? -1) }),
           let used = best.utilization {
            rows.append(QuotaHeadline(id: "week", label: Phrases.key("account:quota.short.week"),
                                      percent: Int(used.rounded()), resetsAt: best.resetsAt))
        }
        return rows
    }
}

struct QuotaHeadline: Identifiable {
    let id: String
    let label: String
    let percent: Int
    let resetsAt: String?
}

struct BrowserInfo {
    let sessionId: String
    let serverDeviceId: String
    let selfSigned: Bool

    init?(_ value: JSONValue?) {
        guard let value, let sessionId = value.text("sessionId") else { return nil }
        self.sessionId = sessionId
        self.serverDeviceId = value.text("serverDeviceId") ?? ""
        self.selfSigned = value.bool("selfSigned") ?? false
    }
}

struct SessionEvent: Identifiable {
    let sessionId: String
    let runId: String
    let sequence: Int
    let createdAt: String
    let payload: JSONValue

    var id: Int { sequence }
    var type: String { payload.text("type") ?? "" }

    init(sessionId: String, runId: String, sequence: Int, createdAt: String, payload: JSONValue) {
        self.sessionId = sessionId
        self.runId = runId
        self.sequence = sequence
        self.createdAt = createdAt
        self.payload = payload
    }

    init?(_ value: JSONValue?) {
        guard let value,
              let sessionId = value.text("sessionId"),
              let runId = value.text("runId"),
              let sequence = value.int("sequence"),
              let payload = value["payload"]
        else { return nil }
        self.sessionId = sessionId
        self.runId = runId
        self.sequence = sequence
        self.createdAt = value.text("createdAt") ?? ""
        self.payload = payload
    }
}

/// 一帧下行消息。`raw` 保留整帧，取字段时按名字走。
struct Frame {
    let raw: JSONValue
    var type: String { raw.text("type") ?? "" }
    subscript(key: String) -> JSONValue? { raw[key] }

    init(_ raw: JSONValue) { self.raw = raw }

    static func parse(_ text: String) -> Frame? {
        guard let value = JSONValue.parse(text) else { return nil }
        return Frame(value)
    }

    var requestId: String? { raw.text("requestId") }
    var errorCode: String? { raw.text("code") }
    var errorMessage: String? { raw.text("message") }
    var ok: Bool? { raw.bool("ok") }

    func text(_ key: String) -> String? { raw.text(key) }
    func int(_ key: String) -> Int? { raw.int(key) }
    func bool(_ key: String) -> Bool? { raw.bool(key) }
    func list(_ key: String) -> [JSONValue]? { raw.list(key) }
    func double(_ key: String) -> Double? { raw.double(key) }
}

/// 时间：协议里都是带毫秒的 ISO 8601。
enum Time {
    private static let withFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let plain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
    private static let display: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
    private static let dayDisplay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    static func parse(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        return withFraction.date(from: text) ?? plain.date(from: text)
    }

    static func clock(_ iso: String?) -> String {
        guard let date = parse(iso) else { return "" }
        return display.string(from: date)
    }

    static func stamp(_ iso: String?) -> String {
        guard let date = parse(iso) else { return "" }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return display.string(from: date) }
        if calendar.isDateInYesterday(date) { return "昨天 " + display.string(from: date) }
        return dayDisplay.string(from: date)
    }

    /// 「1 分 20 秒」这样的时长。
    static func span(_ milliseconds: Double) -> String {
        let seconds = Int(max(0, milliseconds) / 1000)
        if seconds < 60 { return Phrases.key("common:span.seconds", ["s": String(seconds)]) }
        if seconds < 3600 {
            return Phrases.key("common:span.minutes", ["m": String(seconds / 60), "s": String(seconds % 60)])
        }
        return Phrases.key("common:span.hours", ["h": String(seconds / 3600), "m": String((seconds % 3600) / 60)])
    }

    static func between(_ from: String?, _ to: String?) -> Double? {
        guard let from = parse(from), let to = parse(to) else { return nil }
        return to.timeIntervalSince(from) * 1000
    }

    /// 「刚刚 / 5 分钟 / 2 小时」。
    static func ago(_ iso: String?) -> String {
        guard let date = parse(iso) else { return "" }
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 60 { return Phrases.key("common:ago.now") }
        if seconds < 3600 { return Phrases.key("common:ago.minutes", ["n": String(seconds / 60)]) }
        if seconds < 86_400 { return Phrases.key("common:ago.hours", ["n": String(seconds / 3600)]) }
        return Phrases.key("common:ago.days", ["n": String(seconds / 86_400)])
    }
}
