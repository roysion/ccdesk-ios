import Combine
import Foundation
import SwiftUI

enum Phase: Equatable {
    case idle
    case connecting(String)
    case ready
    case failed(String)

    var isReady: Bool { self == .ready }
}

struct HistoryState {
    var firstSequence: Int = 0
    var lastSequence: Int = 0
    var hasEarlier: Bool = false
    var loadingEarlier: Bool = false
    var loaded: Bool = false
}

struct LiveFragment {
    var payload: JSONValue
    var runId: String
    var at: String
}

struct TrustPrompt: Identifiable {
    let id = UUID()
    let fingerprint: String
}

/// 一条连接以及它带回的全部数据。
@MainActor
final class AppModel: ObservableObject {
    let prefs = Prefs()
    let net = Net()

    @Published private(set) var phase: Phase = .idle
    @Published var serverVersion = ""
    @Published var adapter = ""
    @Published var protocolVersion = 32
    @Published var connectionId = ""
    @Published var browser: BrowserInfo?
    @Published var serverDeviceId = ""
    @Published var sessions: [SessionInfo] = []
    @Published var projects: [ProjectInfo] = []
    @Published var devices: [DeviceInfo] = []
    @Published var quota: QuotaInfo = .empty
    @Published var notice: String?
    @Published var trustPrompt: TrustPrompt?
    @Published var selectedSessionId: String?
    /// 连上过一次之后，断线也留在会话界面，用横幅提示重连。
    @Published var everReady = false
    /// 原生模型目录，来自 `native.capabilities`。
    @Published var models: [ModelOption] = []
    /// 上下文占用，来自 `native.metrics`。
    @Published var contextPercent: Int?
    /// 需要人处理、但当前没打开的会话（别的电脑上跑到等你审批也是）。
    @Published var attention: Set<String> = []
    /// 一个会话的累计用量，按需向服务端要。
    @Published var sessionStats: [String: SessionStats] = [:]
    /// 对话内容的版本号：事件/片段到达时合并刷新，界面只认它。
    @Published private(set) var revision = 0
    /// 插件、用量、每个会话的后台任务清单、离线待发。
    @Published var plugins: [PluginInfo] = []
    @Published var usageReport: UsageReport?
    @Published var tasks: [String: [TaskRef]] = [:]
    @Published var queued: [QueuedMessage] = []
    @Published var instructionsText = ""
    @Published var instructionsVersion = ""
    @Published var cliSettings: JSONValue = .null
    let lock = AppLock()
    let schedules = Schedules()
    let voice = VoiceInput()
    let speaker = Speaker()
    /// 正在看的终端（直连模式才有）。
    @Published var terminal: TerminalState?
    /// 服务端的文件面板能力与那条会话（一直同一个对象，换目标时重连）。
    @Published var filesState: FilesState?
    let files = FilesSession()

    var eventsBySession: [String: [SessionEvent]] = [:]
    var liveBySession: [String: LiveFragment] = [:]
    var historyBySession: [String: HistoryState] = [:]

    var credential = ""
    var totp = ""
    var mode: ConnectionMode = .service
    var endpoint: Endpoint?
    var cookie = ""
    /// 文件面板要用的一条通道密钥（`tunnel.offer` 给的）。
    var tunnelConnectionId = ""
    @Published var tunnelSecret = ""

    private var historyChunks: [String: String] = [:]
    private var pending: [String: (ok: ((Frame) -> Void)?, fail: ((Frame) -> Void)?)] = [:]
    private var notified: Set<String> = []
    private var turnCache: [String: (key: String, turns: [Turn])] = [:]
    private var reconnectAttempt = 0
    private var reconnectTask: Task<Void, Never>?
    private var keepAliveTask: Task<Void, Never>?
    private var handshakeSent = false
    private var dirty = false
    private var flushTask: Task<Void, Never>?
    var lastSubscribe: [String: Date] = [:]
    var historyBusy: Set<String> = []
    private var childObservers: [AnyCancellable] = []
    private var handshakeAccepted = false
    private var fallbackAttempted = false

    init() {
        NotificationRouter.shared.configure()
        lock.configure(prefs.value.appLock)
        // 子对象（设置、定时任务、语音、锁、文件）变了，也让观察 AppModel 的界面重画
        let children: [ObservableObjectPublisher] = [
            prefs.objectWillChange, schedules.objectWillChange,
            voice.objectWillChange, lock.objectWillChange, files.objectWillChange,
        ]
        for publisher in children {
            publisher.sink { [weak self] in self?.objectWillChange.send() }
                .store(in: &childObservers)
        }
        net.onFrame = { [weak self] frame in self?.handle(frame) }
        net.onOpened = { [weak self] in self?.socketOpened() }
        net.onClosed = { [weak self] code, reason in self?.socketClosed(code: code, reason: reason) }
        net.watchCertificate()
    }

    // MARK: - 会话数据

    func events(_ sessionId: String) -> [SessionEvent] {
        eventsBySession[sessionId] ?? []
    }

    /// 已落库事件，加上正在流式到达的那一段。
    func shown(_ sessionId: String) -> [SessionEvent] {
        var list = eventsBySession[sessionId] ?? []
        if let live = liveBySession[sessionId] {
            let sequence = (list.last?.sequence ?? 0) + 1
            list.append(SessionEvent(sessionId: sessionId, runId: live.runId,
                                     sequence: sequence, createdAt: live.at, payload: live.payload))
        }
        return list
    }

    func turns(_ sessionId: String) -> [Turn] {
        // 只折最近这一段：更早的靠「载入更早」，不然大会话每帧都要重算上万条事件
        let all = shown(sessionId)
        let list = all.count > 2500 ? Array(all.suffix(2500)) : all
        let key = "\(list.count)-\(list.last?.sequence ?? 0)-\(list.last?.payload.text("text")?.count ?? 0)"
        if let cached = turnCache[sessionId], cached.key == key { return cached.turns }
        let built = Transcript.turns(list)
        turnCache[sessionId] = (key, built)
        return built
    }

    func history(_ sessionId: String) -> HistoryState {
        historyBySession[sessionId] ?? HistoryState()
    }

    func isLoadingHistory(_ sessionId: String) -> Bool {
        historyBusy.contains(sessionId)
    }

    /// 打开会话前先铺本地缓存：断网/慢网也能立刻看到内容。
    func primeFromCache(_ sessionId: String) {
        guard (eventsBySession[sessionId] ?? []).isEmpty else { return }
        let cached = HistoryCache.load(sessionId)
        guard !cached.isEmpty else { return }
        eventsBySession[sessionId] = cached
        var state = historyBySession[sessionId] ?? HistoryState()
        state.firstSequence = cached.first?.sequence ?? 0
        state.lastSequence = cached.last?.sequence ?? 0
        state.loaded = true
        historyBySession[sessionId] = state
        revision &+= 1
        Diagnostics.shared.note("缓存：\(sessionId.prefix(8)) 载入 \(cached.count) 条（到 \(state.lastSequence)）")
    }

    /// 订阅了却迟迟没有快照：丢掉本地游标，从头再订一次。
    func armHistoryTimeout(_ sessionId: String) {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self else { return }
            guard self.historyBusy.contains(sessionId) else { return }
            Diagnostics.shared.note("⚠︎ 4 秒没有快照，强制重订 \(sessionId.prefix(8))")
            self.forceResubscribe(sessionId)
        }
    }

    var activeSession: SessionInfo? {
        guard let selected = selectedSessionId else { return nil }
        return sessions.first { $0.id == selected }
    }

    /// 服务器最近一次握手用的证书指纹。
    var lastObservedFingerprint: String? { net.lastObservedFingerprint }

    /// 直连模式下才有桌面端的全套命令（分叉、移动项目等）。
    var desktopCommandsAvailable: Bool { mode == .service }

    func refreshStats(_ sessionId: String? = nil) {
        guard let id = sessionId ?? selectedSessionId else { return }
        send("session.stats", ["sessionId": id])
    }

    /// 额度属于账号，服务端只在有人要求时重新向官方读一次。
    func refreshQuota() {
        guard let id = selectedSessionId ?? sessions.first?.id else { return }
        send("session.status", ["sessionId": id, "quota": true], onFail: { _ in })
    }

    /// 模型目录由 CLI 报出（`native.capabilities`）；新会话还没有运行过时，主动读一次状态就有了。
    func refreshModels() {
        guard models.isEmpty, let id = selectedSessionId ?? sessions.first?.id else { return }
        send("session.status", ["sessionId": id], onFail: { _ in })
    }

    func session(_ id: String) -> SessionInfo? { sessions.first { $0.id == id } }

    func deviceName(_ id: String?) -> String {
        guard let id else { return "" }
        if id == serverDeviceId { return Phrases.key("common:device.server") }
        return devices.first { $0.id == id }?.name ?? ""
    }

    func projectName(_ session: SessionInfo) -> String {
        for project in projects where project.path == session.projectPath {
            if project.device.id == session.device?.id { return project.displayName }
        }
        return (session.projectPath as NSString).lastPathComponent
    }

    /// 会话按「设备 → 项目」分组；`ready` 表示那台电脑现在能不能执行命令。
    var groupedSessions: [(deviceId: String, device: String, ready: Bool,
                           projects: [(name: String, sessions: [SessionInfo])])] {
        var order: [String] = []
        var buckets: [String: [String: [SessionInfo]]] = [:]
        for session in sessions {
            let device = session.device?.id ?? ""
            let project = projectName(session)
            if buckets[device] == nil {
                buckets[device] = [:]
                order.append(device)
            }
            buckets[device]?[project, default: []].append(session)
        }
        return order.map { deviceId in
            let projects = (buckets[deviceId] ?? [:])
                .map { (name: $0.key, sessions: $0.value.sorted { $0.updatedAt > $1.updatedAt }) }
                .sorted { ($0.sessions.first?.updatedAt ?? "") > ($1.sessions.first?.updatedAt ?? "") }
            let ready = devices.first { $0.id == deviceId }?.ready ?? false
            return (deviceId: deviceId, device: deviceName(deviceId), ready: ready, projects: projects)
        }
    }

    var onlineDevices: [DeviceInfo] { devices.filter { !$0.isServer } }

    // MARK: - 连接

    func connect(mode: ConnectionMode, address: String, credential: String, totp: String) async {
        disconnect(silently: true)
        guard let endpoint = Endpoint(address) else {
            phase = .failed(NetError.badAddress.localizedDescription)
            return
        }
        self.endpoint = endpoint
        self.mode = mode
        self.credential = credential
        self.totp = totp
        fallbackAttempted = false
        handshakeAccepted = false
        net.delegate.pin = NetDelegate.normalize(prefs.value.fingerprint)
        phase = .connecting("正在检查服务器")

        do {
            let health = try await net.preflight(endpoint)
            protocolVersion = health.version
            adapter = health.adapter
            if mode == .web {
                phase = .connecting("正在登录")
                cookie = try await webCookie(endpoint)
            }
            phase = .connecting("正在建立通道")
            try openSocket()
        } catch {
            phase = .failed(message(for: error))
        }
    }

    private func openSocket() throws {
        guard let endpoint else { throw NetError.badAddress }
        var headers: [String: String] = [:]
        if mode == .web {
            headers["Origin"] = originHeader(endpoint)
            headers["Cookie"] = cookie
        }
        guard let url = mode == .web ? endpoint.webSocketURL : endpoint.serviceSocketURL else {
            throw NetError.badAddress
        }
        handshakeSent = false
        handshakeAccepted = false
        net.open(url, headers: headers)
    }

    /// 浏览器访问要的 `Origin` 必须与服务端由 `Host` 算出的来源一字不差；
    /// 走反向代理或端口转发时客户端推算的值可能不同，所以留了一个手工覆盖。
    private func originHeader(_ endpoint: Endpoint) -> String {
        let override = prefs.value.originOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        return override.isEmpty ? endpoint.originHeader : override
    }

    private func webCookie(_ endpoint: Endpoint) async throws -> String {
        if let saved = Prefs.cookie,
           let state = await net.cookieState(endpoint, cookie: saved),
           state.bool("authenticated") == true {
            return saved
        }
        let fresh = try await net.login(endpoint, password: credential, code: totp)
        Prefs.cookie = fresh
        return fresh
    }

    func disconnect(silently: Bool = false) {
        reconnectTask?.cancel()
        reconnectTask = nil
        keepAliveTask?.cancel()
        keepAliveTask = nil
        net.close()
        if !silently {
            phase = .idle
            clearSessionData()
        }
    }

    private func clearSessionData() {
        eventsBySession.removeAll()
        liveBySession.removeAll()
        historyBySession.removeAll()
        turnCache.removeAll()
        historyChunks.removeAll()
        sessions = []
        projects = []
        devices = []
        quota = .empty
        selectedSessionId = nil
        everReady = false
        filesState = nil
        tunnelSecret = ""
        files.close()
        terminal = nil
        plugins = []
        usageReport = nil
        tasks = [:]
        queued = []
        schedules.stopTimer()
    }

    private func socketOpened() {
        guard !handshakeSent else { return }
        handshakeSent = true
        if mode == .web {
            net.send(object: ["type": "web.auth", "protocolVersion": protocolVersion])
        } else {
            net.send(object: [
                "type": "auth",
                "protocolVersion": protocolVersion,
                "token": credential,
                "deviceName": prefs.value.deviceName,
                "tunnel": true,
            ])
        }
    }

    private func socketClosed(code: Int, reason: String) {
        guard phase != .idle else { return }
        // 浏览器入口握手没成（Origin 被系统改写、或代理改了 Host）时，用同一份凭据走 /ws 再来一次
        if mode == .web, !handshakeAccepted, !fallbackAttempted, credential.count >= 24 {
            fallbackAttempted = true
            mode = .service
            notice = "浏览器入口没能建立通道，已改用服务凭据直连。"
            Task { await reconnect() }
            return
        }
        phase = .failed(describe(close: code, reason: reason))
        if code == 4001 || code == 4002 { return }
        scheduleReconnect()
    }

    private func describe(close code: Int, reason: String) -> String {
        switch code {
        case 4001:
            return mode == .web
                ? "浏览器访问的登录已失效，请重新登录。"
                : "服务凭据不对，连接被拒绝。"
        case 4002:
            return "客户端与服务端协议版本不一致（服务端 \(serverVersion.isEmpty ? "未知" : serverVersion)）。"
        case 4003:
            return reason.isEmpty ? "服务端拒绝了这条连接。" : "服务端拒绝了这条连接：\(reason)"
        case 1000:
            return "连接已关闭。"
        default:
            return reason.isEmpty ? "连接断开。" : "连接断开：\(reason)"
        }
    }

    private func scheduleReconnect() {
        guard phase != .idle else { return }
        reconnectTask?.cancel()
        reconnectAttempt = min(reconnectAttempt + 1, 6)
        let delay = min(30.0, pow(2.0, Double(reconnectAttempt - 1)))
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.reconnect()
        }
    }

    private func reconnect() async {
        guard endpoint != nil, phase != .idle else { return }
        phase = .connecting("正在重连")
        do {
            if mode == .web, let endpoint {
                cookie = try await webCookie(endpoint)
            }
            try openSocket()
        } catch {
            phase = .failed(message(for: error))
            scheduleReconnect()
        }
    }

    private func message(for error: Error) -> String {
        if let netError = error as? NetError {
            if case .certificate(let fingerprint) = netError {
                trustPrompt = TrustPrompt(fingerprint: fingerprint)
            }
            return netError.localizedDescription
        }
        return error.localizedDescription
    }

    /// 用户核对过指纹后调用：记住它并重连。
    func trustObservedCertificate() {
        guard let prompt = trustPrompt else { return }
        prefs.value.fingerprint = prompt.fingerprint
        trustPrompt = nil
        Task {
            await connect(mode: mode, address: prefs.value.address, credential: credential, totp: totp)
        }
    }

    // MARK: - 帧处理

    private func handle(_ frame: Frame) {
        Diagnostics.shared.count(frame.type)
        if frame.type.hasPrefix("session.") || frame.type == "connection.error" || frame.type == "ready" {
            Diagnostics.shared.note("↓ \(frame.type) \(frame.requestId.map { String($0.prefix(8)) } ?? "")")
        }
        switch frame.type {
        case "ready":
            applyReady(frame)
        case "devices":
            devices = (frame.list("devices") ?? []).compactMap { DeviceInfo($0) }
        case "plugins":
            plugins = (frame.list("plugins") ?? []).compactMap { PluginInfo($0) }
        case "usage.page":
            usageReport = UsageReport(frame.raw)
        case "settings.state":
            cliSettings = frame["values"] ?? .null
            Diagnostics.shared.note("settings.state keys=\(cliSettings.object?.count ?? -1)")
        case "instructions.state":
            instructionsText = frame.text("text") ?? instructionsText
            instructionsVersion = frame.text("version") ?? instructionsVersion
        case "projects":
            projects = (frame.list("projects") ?? []).compactMap { ProjectInfo($0) }
        case "session.updated":
            if let session = SessionInfo(frame["session"]) { upsert(session) }
        case "session.deleted":
            if let id = frame.text("sessionId") { removeSession(id) }
        case "quota":
            quota = QuotaInfo(frame.raw)
        case "session.stats":
            if let id = frame.text("sessionId") { sessionStats[id] = SessionStats(frame.raw) }
        case "session.snapshot":
            applySnapshot(frame)
        case "session.history.part":
            applyChunk(frame)
        case "session.event":
            if let event = SessionEvent(frame["event"]) { applyEvent(event) }
        case "session.fragment":
            applyFragment(frame)
        case "response":
            applyResponse(frame)
        case "tunnel.offer":
            tunnelConnectionId = frame.text("connectionId") ?? connectionId
            tunnelSecret = frame.text("secret") ?? ""
        case "terminal.opened":
            if let id = frame.text("terminalId") {
                terminal?.terminalId = id
                terminal?.alive = true
            }
        case "terminal.data":
            let chunk = frame.text("data") ?? ""
            terminal?.append(chunk)
            if let terminal, let id = terminal.terminalId {
                sendRaw(["type": "terminal.ack", "sessionId": terminal.sessionId,
                         "terminalId": id, "bytes": max(1, chunk.utf8.count)])
            }
        case "terminal.closed":
            terminal?.alive = false
            terminal?.exitCode = frame["exitCode"]?.integer
        case "terminal.detached":
            terminal?.alive = false
            notice = "终端已从这里脱离（另一处接手或超时）。"
        case "connection.error":
            connectionError(frame)
        default:
            break
        }
    }

    private func applyReady(_ frame: Frame) {
        serverVersion = frame.text("version") ?? ""
        if let version = frame.int("protocolVersion") { protocolVersion = version }
        adapter = frame.text("adapter") ?? adapter
        connectionId = frame.text("connectionId") ?? ""
        serverDeviceId = frame.text("serverDeviceId") ?? ""
        browser = BrowserInfo(frame["browser"])
        if let list = frame.list("sessions") {
            sessions = list.compactMap { SessionInfo($0) }
        }
        if let list = frame.list("projects") {
            projects = list.compactMap { ProjectInfo($0) }
        }
        quota = QuotaInfo(frame["quota"])
        filesState = FilesState(frame["files"])
        HistoryCache.validate(historyId: frame.text("historyId"))
        phase = .ready
        everReady = true
        handshakeAccepted = true
        TextScale.factor = CGFloat(prefs.value.fontScale)
        Notifier.prepareIfNeeded(prefs.value.notifyApprovals)
        reconnectAttempt = 0

        // 服务凭据直连要先自报身份：同一台手机一直用同一个 ID
        if mode == .service {
            net.send(object: ["type": "device", "id": prefs.value.deviceID, "platform": "darwin"])
        }
        send("quota.watch", ["active": true])
        startKeepAlive()

        startSchedules()
        flushQueue()
        applyPendingNotification()
        consumeIntentText()
        let wanted = prefs.value.lastSessionID.flatMap { id in
            sessions.contains { $0.id == id } ? id : nil
        }
        let newest = sessions.max { $0.updatedAt < $1.updatedAt }?.id
        open(sessionId: wanted ?? newest)
    }

    private func upsert(_ session: SessionInfo) {
        if let index = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions[index] = session
        } else {
            sessions.append(session)
        }
        sessions.sort { $0.updatedAt > $1.updatedAt }
        turnCache.removeValue(forKey: session.id)
        trackAttention(session)
        if session.id == selectedSessionId { syncLiveActivity(session) }
    }

    /// 别的电脑上跑到等你处理时，列表上要能立刻看出来（这里只标记，提醒由 `SessionAttention` 发）。
    private func trackAttention(_ session: SessionInfo) {
        let waiting = session.activeRun?.waiting
        let needs = session.activeRun?.status == "awaiting_approval" && (waiting == "approval" || waiting == "question")
        if session.id == selectedSessionId || !needs {
            attention.remove(session.id)
        } else {
            attention.insert(session.id)
            if prefs.value.notifyApprovals { notifyOnce(session) }
        }
    }

    private func notifyOnce(_ session: SessionInfo) {
        guard let run = session.activeRun else { return }
        let key = "\(session.id)|\(run.id)|\(run.waiting ?? "")"
        guard notified.insert(key).inserted else { return }
        if notified.count > 64 { notified.removeAll() }
        let waiting = run.waiting == "question"
            ? Phrases.key("nav:activity.question")
            : Phrases.key("nav:activity.approval")
        Notifier.post(
            title: session.title,
            body: "\(deviceName(session.device?.id)) · \(waiting)",
            identifier: key
        )
    }

    private func removeSession(_ id: String) {
        sessions.removeAll { $0.id == id }
        eventsBySession.removeValue(forKey: id)
        liveBySession.removeValue(forKey: id)
        historyBySession.removeValue(forKey: id)
        turnCache.removeValue(forKey: id)
        if selectedSessionId == id { selectedSessionId = nil }
    }

    private func applySnapshot(_ frame: Frame) {
        guard let session = SessionInfo(frame["session"]) else { return }
        let incoming = (frame.list("events") ?? []).compactMap { SessionEvent($0) }
        let mode = frame.text("mode") ?? "replace"
        let reset = frame.bool("reset") ?? false
        upsert(session)

        let previous = eventsBySession[session.id] ?? []
        // 服务端可能因为「客户端已经是最新的」而回一个空的 replace —— 那种情况不能把手里的内容清掉
        let shouldReplace = (mode == "replace" || reset) && !(incoming.isEmpty && !previous.isEmpty)
        let held = shouldReplace ? [] : previous
        let list = mode == "prepend" ? merge(incoming, held) : merge(held, incoming)
        eventsBySession[session.id] = list
        liveBySession.removeValue(forKey: session.id)
        turnCache.removeValue(forKey: session.id)

        var state = historyBySession[session.id] ?? HistoryState()
        // 追加式快照（events=0）会带 firstSequence=0，不能拿它覆盖手里已有的起点，
        // 否则再翻页会变成 sequence < 1 —— 永远是空页。
        let incomingFirst = frame.int("firstSequence") ?? 0
        if incomingFirst > 0 {
            state.firstSequence = incomingFirst
        } else if let firstHeld = list.first?.sequence {
            state.firstSequence = firstHeld
        }
        if mode != "append" || !incoming.isEmpty {
            state.hasEarlier = frame.bool("hasEarlier") ?? state.hasEarlier
        }
        state.lastSequence = max(frame.int("lastSequence") ?? 0, list.last?.sequence ?? 0)
        state.hasEarlier = frame.bool("hasEarlier") ?? false
        state.loaded = true
        state.loadingEarlier = false
        historyBySession[session.id] = state
        historyBusy.remove(session.id)
        if mode == "prepend", incoming.isEmpty, !state.hasEarlier {
            Diagnostics.shared.note("翻页结果为空，服务端说没有更早的了")
            notice = "没有更早的记录了。"
        }
        if list.isEmpty, state.hasEarlier, state.firstSequence > 1 {
            Diagnostics.shared.note("快照是空的，自动向前翻页 \(session.id.prefix(8))")
            send("session.history", [
                "sessionId": session.id,
                "beforeSequence": max(1, state.firstSequence),
                "afterSequence": 0,
            ])
        }
        Diagnostics.shared.note("快照 \(session.id.prefix(8)) mode=\(mode) events=\(incoming.count) first=\(state.firstSequence) last=\(state.lastSequence) 更早=\(state.hasEarlier ? 1 : 0) 库里=\(list.count)")
        dirty = true
        revision &+= 1
    }

    /// 两段事件合并：按 sequence 去重排序。
    private func merge(_ first: [SessionEvent], _ second: [SessionEvent]) -> [SessionEvent] {
        var seen = Set<Int>()
        var result: [SessionEvent] = []
        for event in first + second where !seen.contains(event.sequence) {
            seen.insert(event.sequence)
            result.append(event)
        }
        return result.sorted { $0.sequence < $1.sequence }
    }

    /// 事件到达后合并成一次界面刷新（60ms 一批），避免逐字重排。
    private func markDirty(_ sessionId: String) {
        guard sessionId == selectedSessionId else { return }
        dirty = true
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard let self else { return }
            self.flushTask = nil
            guard self.dirty else { return }
            self.dirty = false
            self.revision &+= 1
        }
    }

    private func applyEvent(_ event: SessionEvent) {
        // 同一运行里任何一条落库事件到达，正在流式的那段就被它取代
        liveBySession.removeValue(forKey: event.sessionId)
        var list = eventsBySession[event.sessionId] ?? []
        if let index = list.firstIndex(where: { $0.sequence == event.sequence }) {
            list[index] = event
        } else {
            list.append(event)
            list.sort { $0.sequence < $1.sequence }
        }
        eventsBySession[event.sessionId] = list
        turnCache.removeValue(forKey: event.sessionId)
        var state = historyBySession[event.sessionId] ?? HistoryState()
        state.lastSequence = max(state.lastSequence, event.sequence)
        if state.firstSequence == 0 { state.firstSequence = event.sequence }
        historyBySession[event.sessionId] = state
        markDirty(event.sessionId)

        if event.type == "native.tasks" {
            let list = (event.payload.list("tasks") ?? []).compactMap { item -> TaskRef? in
                guard let id = item.text("id") else { return nil }
                return TaskRef(id: id, kind: item.text("kind") ?? "", description: item.text("description") ?? "")
            }
            tasks[event.sessionId] = list
        }
        HistoryCache.saveThrottled(event.sessionId, eventsBySession[event.sessionId] ?? [])

        if event.sessionId == selectedSessionId {
            if event.type == "native.capabilities", let list = event.payload.list("models") {
                models = list.compactMap { item -> ModelOption? in
                    guard let value = item.text("value") else { return nil }
                    return ModelOption(value: value, name: item.text("displayName") ?? value)
                }
            }
            if event.type == "native.metrics" {
                contextPercent = event.payload["context"]?["percentage"]?.integer
            }
        }
    }

    private func applyFragment(_ frame: Frame) {
        guard let sessionId = frame.text("sessionId"), let incoming = frame["payload"] else { return }
        let runId = frame.text("runId") ?? ""
        if let open = liveBySession[sessionId], continues(open.payload, incoming) {
            liveBySession[sessionId] = LiveFragment(
                payload: appending(open.payload, incoming),
                runId: runId.isEmpty ? open.runId : runId,
                at: open.at
            )
        } else {
            liveBySession[sessionId] = LiveFragment(payload: incoming, runId: runId, at: ISO.now())
        }
        turnCache.removeValue(forKey: sessionId)
        markDirty(sessionId)
    }

    /// 连着上一条片段吗：同一个 messageId，或同一个工具的同一条流。
    private func continues(_ open: JSONValue, _ next: JSONValue) -> Bool {
        guard open.text("type") == next.text("type") else { return false }
        if let messageId = open.text("messageId") { return messageId == next.text("messageId") }
        guard open.text("toolId") == next.text("toolId") else { return false }
        if open.text("type") != "tool.output" { return true }
        return open.text("stream") == next.text("stream")
    }

    private func appending(_ open: JSONValue, _ next: JSONValue) -> JSONValue {
        guard var fields = open.object else { return next }
        let current = fields["text"]?.string ?? ""
        fields["text"] = .string(current + (next.text("text") ?? ""))
        return .object(fields)
    }

    private func applyChunk(_ frame: Frame) {
        guard let requestId = frame.requestId else { return }
        let last = frame.bool("last") == true
        // 回执先发：服务端 30 秒收不到就 history_stalled，不能等服务渲染完
        if !last {
            net.send(object: ["type": "session.history.next", "requestId": requestId])
        }
        historyChunks[requestId, default: ""] += frame.text("data") ?? ""
        if last {
            let text = historyChunks.removeValue(forKey: requestId) ?? ""
            if let value = JSONValue.parse(text), let messages = value.array {
                for message in messages { handle(Frame(message)) }
            }
            markDirty(selectedSessionId ?? "")
        }
    }

    private func applyResponse(_ frame: Frame) {
        guard let requestId = frame.requestId else { return }
        let entry = pending.removeValue(forKey: requestId)
        if frame.ok == true {
            entry?.ok?(frame)
        } else {
            if let fail = entry?.fail {
                fail(frame)
            } else {
                let text = frame.text("phrase") ?? frame.text("message") ?? ""
                if !text.isEmpty { notice = text }
            }
        }
    }

    private func connectionError(_ frame: Frame) {
        let text = frame.text("phrase") ?? frame.text("message") ?? "连接被拒绝。"
        notice = text
        if let service = frame.text("service") { serverVersion = service }
        phase = .failed(text)
    }

    private func startKeepAlive() {
        keepAliveTask?.cancel()
        guard mode == .web else { return }
        keepAliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50 * 1_000_000_000)
                guard let self else { return }
                if self.phase.isReady {
                    self.net.send(object: ["type": "web.activity"])
                }
            }
        }
    }

    // MARK: - 收发

    /// 终端控制帧没有 requestId，直接发。
    func sendRaw(_ body: [String: Any]) {
        net.send(object: body)
    }

    @discardableResult
    func send(
        _ type: String,
        _ extra: [String: Any] = [:],
        onOK: ((Frame) -> Void)? = nil,
        onFail: ((Frame) -> Void)? = nil
    ) -> String {
        let requestId = UUID().uuidString
        var body: [String: Any] = ["type": type, "requestId": requestId]
        for (key, value) in extra { body[key] = value }
        if onOK != nil || onFail != nil { pending[requestId] = (onOK, onFail) }
        net.send(object: body)
        return requestId
    }
}

enum ISO {
    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func now() -> String { formatter.string(from: Date()) }
}
