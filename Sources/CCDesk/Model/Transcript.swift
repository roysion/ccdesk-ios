import Foundation

/// 工具调用的状态。
enum ToolState: String {
    case requested, approval, running, completed, cancelled, denied, failed, unknown

    static func of(_ raw: String?) -> ToolState { ToolState(rawValue: raw ?? "") ?? .unknown }

    var isFinished: Bool {
        switch self {
        case .completed, .cancelled, .denied, .failed, .unknown: return true
        default: return false
        }
    }
}

/// 事件折出来的一个条目：一条消息、一次工具调用、一条说明，共用这个结构。
struct Item: Identifiable {
    enum Kind { case user, assistant, thinking, notice, note, compact, tool }

    let id: String
    let kind: Kind
    let runId: String
    var at: String

    // 文本
    var text: String = ""
    var isError: Bool = false
    var continued: Bool = false
    var terminal: Bool = false
    var delivery: String?
    var doneAt: String?

    // 工具
    var toolName: String = ""
    var toolInput: String = "{}"
    var toolTarget: String = ""
    var approvalId: String?
    var approvalReason: String?
    var safetyCheck: Bool = false
    var deadline: Date?
    var expired: Bool = false
    var resolved: Bool = false
    var state: ToolState = .requested
    var endedAt: String?
    var output: String?
    var liveOutput: String?
    var elapsedSeconds: Double?
    var taskId: String?
    var exitCode: Int?
    var planMode: String?
    var planEdited: Bool = false

    var isPlan: Bool { kind == .tool && toolName == "ExitPlanMode" }
    var isQuestion: Bool { kind == .tool && toolName == "AskUserQuestion" }
}

enum Step: Identifiable {
    case item(Item)
    case work(id: String, items: [Item])

    var id: String {
        switch self {
        case .item(let item): return item.id
        case .work(let id, _): return id
        }
    }

    var items: [Item] {
        switch self {
        case .item(let item): return [item]
        case .work(_, let items): return items
        }
    }
}

struct TurnStats {
    var messageId: String?
    var requests: Int = 0
    var inputTokens: Double = 0
    var outputTokens: Double = 0
    var cacheReadTokens: Double = 0
    var cacheCreationTokens: Double = 0
    var modelMs: Double = 0
    var ttftMs: Double?
    var outputPerSecond: Double?
    var partial: Bool = false
}

/// 一次提问，以及到下一次提问之间的全部过程。
struct Turn: Identifiable {
    let id: String
    var joined: Bool = false
    var question: Item?
    var steps: [Step] = []
    var answer: Item?
    var notices: [Item] = []
    var startedAt: String = ""
    var endedAt: String?
    var continuations: [String] = []
    var pausedMs: Double = 0
    var tools: Int = 0
    var outcome: String?
    var stats: TurnStats?

    /// 正在等用户答复的审批（工具条目）。
    var pendingApproval: Item? {
        for step in steps {
            if let item = step.items.first(where: { $0.state == .approval && !$0.resolved }) { return item }
        }
        return nil
    }

    var duration: Double {
        guard let end = endedAt, let total = Time.between(startedAt, end) else { return 0 }
        return max(0, total - pausedMs)
    }
}

enum Transcript {
    /// 事件 → 条目（桌面端 `transcript.ts` 的移植）。
    static func items(_ events: [SessionEvent]) -> [Item] {
        var items: [Item] = []
        var byId: [String: Int] = [:]
        var byApproval: [String: Int] = [:]
        var compacting: (index: Int, runId: String)?
        var terminals: Set<String> = []

        func add(_ item: Item) {
            byId[item.id] = items.count
            items.append(item)
        }

        for event in events {
            let payload = event.payload
            let at = event.createdAt
            let runId = event.runId
            let type = payload.text("type") ?? ""

            if type == "run.status" && payload.text("surface") == "terminal" { terminals.insert(runId) }

            switch type {
            case "message.user":
                let continued = payload.bool("continued") ?? false
                var item = Item(id: payload.text("messageId") ?? UUID().uuidString, kind: .user, runId: runId, at: at)
                item.continued = continued
                item.text = continued ? Phrases.key("session:note.continued") : (payload.text("text") ?? "")
                item.terminal = terminals.contains(runId)
                add(item)

            case "message.delivery":
                if let id = payload.text("messageId"), let index = byId[id], items[index].kind == .user {
                    items[index].delivery = payload.text("status")
                }

            case "text.delta":
                let text = payload.text("text") ?? ""
                if let id = payload.text("messageId"), let index = byId[id], items[index].kind == .assistant {
                    items[index].text += text
                    items[index].doneAt = at
                } else {
                    add(Item(id: payload.text("messageId") ?? UUID().uuidString,
                             kind: .assistant, runId: runId, at: at, text: text))
                }

            case "thinking.delta":
                let text = payload.text("text") ?? ""
                guard !text.isEmpty else { break }
                let id = "thinking-\(payload.text("messageId") ?? UUID().uuidString)"
                if let index = byId[id] {
                    items[index].text += text
                } else {
                    add(Item(id: id, kind: .thinking, runId: runId, at: at, text: text))
                }

            case "tool.requested":
                var item = Item(id: payload.text("toolId") ?? UUID().uuidString, kind: .tool, runId: runId, at: at)
                item.toolName = payload.text("name") ?? ""
                item.toolInput = payload.text("input") ?? "{}"
                item.toolTarget = payload.text("target") ?? ""
                add(item)

            case "approval.requested":
                guard let toolId = payload.text("toolId"), let index = byId[toolId], items[index].kind == .tool else {
                    break
                }
                items[index].approvalId = payload.text("approvalId")
                items[index].approvalReason = payload.text("reason")
                items[index].safetyCheck = payload.bool("safetyCheck") ?? false
                items[index].deadline = Time.parse(payload.text("deadline"))
                items[index].state = .approval
                if let approvalId = payload.text("approvalId") { byApproval[approvalId] = index }

            case "tool.input":
                if let toolId = payload.text("toolId"), let index = byId[toolId], items[index].kind == .tool {
                    items[index].toolInput = payload.text("input") ?? "{}"
                }

            case "tool.input.delta":
                if let toolId = payload.text("toolId"), let index = byId[toolId], items[index].kind == .tool {
                    if items[index].toolInput == "{}" { items[index].toolInput = "" }
                    items[index].toolInput += payload.text("text") ?? ""
                }

            case "approval.held":
                if let approvalId = payload.text("approvalId"), let index = byApproval[approvalId] {
                    items[index].deadline = nil
                }

            case "approval.resolved":
                if let approvalId = payload.text("approvalId"), let index = byApproval[approvalId] {
                    let allowed = payload.bool("allowed") ?? false
                    items[index].resolved = true
                    items[index].deadline = nil
                    items[index].expired = payload.bool("expired") ?? false
                    items[index].state = allowed ? .running : .denied
                    if let mode = payload.text("mode") { items[index].planMode = mode }
                    items[index].planEdited = payload.bool("edited") ?? false
                }

            case "native.mode":
                let mode = payload.text("permissionMode") ?? ""
                let text = mode == "plan"
                    ? Phrases.key("session:note.planMode")
                    : Phrases.key("session:note.modeChanged", ["mode": Phrases.key("session:mode.\(mode).name")])
                add(Item(id: "mode-\(event.sequence)", kind: .note, runId: runId, at: at, text: text))

            case "tool.result":
                if let toolId = payload.text("toolId"), let index = byId[toolId], items[index].kind == .tool {
                    let raw = payload.text("output") ?? ""
                    items[index].resolved = true
                    items[index].state = ToolState.of(payload.text("status"))
                    items[index].endedAt = at
                    items[index].output = payload.text("phrase") ?? raw
                    items[index].exitCode = payload["exitCode"]?.integer
                }

            case "tool.output":
                if let toolId = payload.text("toolId"), let index = byId[toolId], items[index].kind == .tool {
                    items[index].liveOutput = (items[index].liveOutput ?? "") + (payload.text("text") ?? "")
                    items[index].state = .running
                }

            case "tool.task":
                if let toolId = payload.text("toolId"), let index = byId[toolId], items[index].kind == .tool {
                    items[index].taskId = payload.text("taskId")
                }

            case "tool.progress":
                if let toolId = payload.text("toolId"), let index = byId[toolId], items[index].kind == .tool {
                    items[index].elapsedSeconds = payload["elapsedSeconds"]?.number
                    items[index].state = .running
                }

            case "native.notice":
                let said = payload.text("text") ?? ""
                if said == "compacting" {
                    if compacting == nil || compacting?.runId != runId {
                        add(Item(id: "compact-\(event.sequence)", kind: .compact, runId: runId, at: at))
                        compacting = (items.count - 1, runId)
                    }
                } else if !["null", "status", "requesting", "idle"].contains(said) && !said.isEmpty {
                    add(Item(id: "native-\(event.sequence)", kind: .note, runId: runId, at: at, text: said))
                }

            case "native.compact":
                let index: Int
                if let open = compacting, open.runId == runId {
                    index = open.index
                } else {
                    add(Item(id: "compact-\(event.sequence)", kind: .compact, runId: runId, at: at))
                    index = items.count - 1
                }
                items[index].output = payload.text("trigger")
                items[index].elapsedSeconds = payload["previousTokens"]?.number
                items[index].doneAt = at
                compacting = nil

            case "run.error":
                var item = Item(id: "error-\(event.sequence)", kind: .notice, runId: runId, at: at)
                item.text = payload.text("phrase") ?? payload.text("message") ?? Phrases.key("service:failed")
                item.isError = true
                add(item)

            case "run.status":
                if payload.text("status") == "cancelled" {
                    var item = Item(id: "status-\(event.sequence)", kind: .notice, runId: runId, at: at)
                    item.text = payload.text("reason") ?? Phrases.key("session:note.stopped")
                    add(item)
                }

            default:
                break
            }
        }
        return items
    }

    /// 条目 → 回合（桌面端 `conversation()` 的移植）。
    static func turns(_ events: [SessionEvent]) -> [Turn] {
        var ended: [String: String] = [:]
        var endedHow: [String: String] = [:]
        var stops: [String: [String]] = [:]

        for event in events where event.type == "run.status" {
            let payload = event.payload
            let runId = event.runId
            let status = payload.text("status") ?? ""
            if payload.text("surface") == "terminal" && payload.text("activity") == "idle" {
                stops[runId, default: []].append(event.createdAt)
            } else if ["completed", "cancelled", "failed"].contains(status) || payload.text("waiting") == "background" {
                ended[runId] = event.createdAt
                endedHow[runId] = status
                stops[runId, default: []].append(event.createdAt)
            } else if status == "running" {
                ended.removeValue(forKey: runId)
                endedHow.removeValue(forKey: runId)
            }
        }

        func outcome(_ runId: String) -> String? {
            guard let how = endedHow[runId], how == "cancelled" || how == "failed" else { return nil }
            return how
        }

        var turns: [Turn] = []
        var runId = ""
        var latestSeen: [String: String] = [:]

        for item in items(events) {
            if item.kind == .user && item.continued && !turns.isEmpty {
                let index = turns.count - 1
                turns[index].steps.append(contentsOf: turns[index].notices.map { Step.item($0) })
                turns[index].notices = []
                turns[index].continuations.append(item.id)
                if let stopped = Time.parse(ended[runId]), let asked = Time.parse(item.at) {
                    turns[index].pausedMs += max(0, asked.timeIntervalSince(stopped) * 1000)
                }
                runId = item.runId
                continue
            }

            if turns.isEmpty || item.kind == .user {
                let joined = !turns.isEmpty && item.runId == runId && !(item.kind == .user && item.terminal)
                if !turns.isEmpty && turns[turns.count - 1].endedAt == nil {
                    let index = turns.count - 1
                    if joined {
                        let from = turns[index].startedAt
                        turns[index].endedAt = stops[runId]?.last { $0 >= from && $0 <= item.at } ?? item.at
                    } else {
                        turns[index].endedAt = ended[runId] ?? item.at
                        turns[index].outcome = outcome(runId)
                    }
                }
                turns.append(Turn(id: item.id, joined: joined, startedAt: item.at))
            }

            runId = item.runId
            let index = turns.count - 1
            let latest = [item.at, item.doneAt, item.endedAt].compactMap { $0 }.max() ?? item.at
            if item.kind != .note && (latestSeen[turns[index].id] ?? "") < latest {
                latestSeen[turns[index].id] = latest
            }

            switch item.kind {
            case .user:
                turns[index].question = item
            case .notice:
                turns[index].notices.append(item)
            case .assistant, .note, .compact:
                turns[index].steps.append(.item(item))
            case .tool, .thinking:
                if item.isPlan {
                    turns[index].steps.append(.item(item))
                    turns[index].tools += 1
                } else if case .work(let id, let existing)? = turns[index].steps.last {
                    var list = existing
                    list.append(item)
                    turns[index].steps[turns[index].steps.count - 1] = .work(id: id, items: list)
                    if item.kind == .tool { turns[index].tools += 1 }
                } else {
                    turns[index].steps.append(.work(id: item.id, items: [item]))
                    if item.kind == .tool { turns[index].tools += 1 }
                }
            }
        }

        if let last = turns.last, last.endedAt == nil {
            let index = turns.count - 1
            if let finished = ended[runId] {
                turns[index].endedAt = finished
                turns[index].outcome = outcome(runId)
            } else if last.question?.terminal == true {
                turns[index].endedAt = stops[runId]?.last { $0 >= last.startedAt }
            }
        }

        // 单轮用量：同一 messageId 后到的覆盖先到的，多条来源合并
        var reports: [String: TurnStats] = [:]
        for event in events where event.type == "turn.stats" {
            if let messageId = event.payload.text("messageId") { reports[messageId] = stats(event.payload) }
        }
        for index in turns.indices {
            var parts: [TurnStats] = []
            if let id = turns[index].question?.id, let report = reports[id] { parts.append(report) }
            for id in turns[index].continuations { if let report = reports[id] { parts.append(report) } }
            if parts.count == 1 { turns[index].stats = parts[0] }
            else if parts.count > 1 { turns[index].stats = combine(parts) }
        }

        // 末尾连续的说明归到 notices，之前那段 assistant 文本是这一轮的答案
        for index in turns.indices where turns[index].endedAt != nil {
            var end = turns[index].steps.count
            while end > 0 {
                if case .item(let item) = turns[index].steps[end - 1], item.kind == .note { end -= 1 } else { break }
            }
            guard end > 0, case .item(let candidate) = turns[index].steps[end - 1], candidate.kind == .assistant else {
                continue
            }
            var trailing: [Item] = []
            for step in turns[index].steps[end...] { trailing.append(contentsOf: step.items) }
            turns[index].steps.removeSubrange((end - 1)...)
            turns[index].notices.insert(contentsOf: trailing, at: 0)
            turns[index].answer = candidate
        }

        return turns
    }

    static func stats(_ payload: JSONValue) -> TurnStats {
        TurnStats(
            messageId: payload.text("messageId"),
            requests: payload.int("requests") ?? 0,
            inputTokens: payload.double("inputTokens") ?? 0,
            outputTokens: payload.double("outputTokens") ?? 0,
            cacheReadTokens: payload.double("cacheReadTokens") ?? 0,
            cacheCreationTokens: payload.double("cacheCreationTokens") ?? 0,
            modelMs: payload.double("modelMs") ?? 0,
            ttftMs: payload.double("ttftMs"),
            outputPerSecond: payload.double("outputPerSecond"),
            partial: payload.bool("partial") ?? false
        )
    }

    private static func combine(_ parts: [TurnStats]) -> TurnStats {
        let timed = parts.filter { $0.ttftMs != nil }
        let weightTotal = timed.reduce(0.0) { $0 + Double(max(1, $1.requests)) }
        let fast = parts.filter { ($0.outputPerSecond ?? 0) > 0 }
        let seconds = fast.reduce(0.0) { $0 + $1.outputTokens / ($1.outputPerSecond ?? 1) }
        let outputTokens = parts.reduce(0.0) { $0 + $1.outputTokens }
        return TurnStats(
            messageId: parts.first?.messageId,
            requests: parts.reduce(0) { $0 + $1.requests },
            inputTokens: parts.reduce(0) { $0 + $1.inputTokens },
            outputTokens: outputTokens,
            cacheReadTokens: parts.reduce(0) { $0 + $1.cacheReadTokens },
            cacheCreationTokens: parts.reduce(0) { $0 + $1.cacheCreationTokens },
            modelMs: parts.reduce(0) { $0 + $1.modelMs },
            ttftMs: weightTotal > 0
                ? timed.reduce(0.0) { $0 + ($1.ttftMs ?? 0) * Double(max(1, $1.requests)) } / weightTotal
                : nil,
            outputPerSecond: seconds > 0 ? outputTokens / seconds : nil,
            partial: parts.contains { $0.partial }
        )
    }
}
