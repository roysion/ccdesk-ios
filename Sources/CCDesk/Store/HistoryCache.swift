import Foundation

/// 本机历史缓存：断网也能读，秒开。
/// 用 `ready.historyId` 作废：服务端改写历史后，旧的缓存整份丢掉。
enum HistoryCache {
    private static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent("history", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func file(_ sessionId: String) -> URL {
        root.appendingPathComponent(sessionId).appendingPathExtension("json")
    }

    private static func meta() -> URL { root.appendingPathComponent("history-id.txt") }

    private static var currentHistoryId: String? {
        get { try? String(contentsOf: meta(), encoding: .utf8) }
        set {
            if let newValue { try? newValue.write(to: meta(), atomically: true, encoding: .utf8) }
            else { try? FileManager.default.removeItem(at: meta()) }
        }
    }

    /// 服务端换了历史：整份缓存作废。
    static func validate(historyId: String?) {
        guard let historyId else {
            clear()
            return
        }
        if currentHistoryId != historyId {
            clear()
            currentHistoryId = historyId
        }
    }

    static func clear() {
        if let items = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            for item in items where item.lastPathComponent != "history-id.txt" {
                try? FileManager.default.removeItem(at: item)
            }
        }
    }

    static func load(_ sessionId: String) -> [SessionEvent] {
        guard let data = try? Data(contentsOf: file(sessionId)) else { return [] }
        guard let value = JSONValue.parse(data), let list = value.array else { return [] }
        return list.compactMap { SessionEvent($0) }
    }

    private static var lastSaved: [String: Date] = [:]

    /// 事件很密，最多每 2 秒落一次盘，而且不占主线程。
    static func saveThrottled(_ sessionId: String, _ events: [SessionEvent]) {
        let now = Date()
        if let last = lastSaved[sessionId], now.timeIntervalSince(last) < 2 { return }
        lastSaved[sessionId] = now
        let snapshot = events.count > 400 ? Array(events.suffix(400)) : events
        DispatchQueue.global(qos: .utility).async {
            write(sessionId, snapshot)
        }
    }

    static func save(_ sessionId: String, _ events: [SessionEvent], limit: Int = 400) {
        let slice = events.count > limit ? Array(events.suffix(limit)) : events
        write(sessionId, slice)
    }

    private static func write(_ sessionId: String, _ slice: [SessionEvent]) {
        var array: [JSONValue] = []
        for event in slice {
            array.append(.object([
                "sessionId": .string(event.sessionId),
                "runId": .string(event.runId),
                "sequence": .number(Double(event.sequence)),
                "createdAt": .string(event.createdAt),
                "payload": event.payload,
            ]))
        }
        guard let data = try? JSONSerialization.data(withJSONObject: array.map(jsonToAny)) else { return }
        try? data.write(to: file(sessionId))
    }

    /// JSONValue → 可序列化的 Any（缓存文件用）。
    private static func jsonToAny(_ value: JSONValue) -> Any {
        switch value {
        case .null: return NSNull()
        case .bool(let flag): return flag
        case .number(let number): return number
        case .string(let text): return text
        case .array(let items): return items.map(jsonToAny)
        case .object(let fields): return fields.mapValues(jsonToAny)
        }
    }
}
