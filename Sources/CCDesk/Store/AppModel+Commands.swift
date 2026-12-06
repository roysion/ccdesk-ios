import Foundation

extension AppModel {
    // MARK: 订阅与历史

    func open(sessionId: String?) {
        guard let sessionId else {
            selectedSessionId = nil
            return
        }
        if selectedSessionId == sessionId && history(sessionId).loaded { return }
        selectedSessionId = sessionId
        prefs.value.lastSessionID = sessionId
        attention.remove(sessionId)
        // 3 秒内对同一条会话只订一次：界面里有两处会调 open，重复订阅会让服务端把上一次投递取消掉
        if let last = lastSubscribe[sessionId], Date().timeIntervalSince(last) < 3 { return }
        lastSubscribe[sessionId] = Date()
        primeFromCache(sessionId)
        let state = history(sessionId)
        historyBusy.insert(sessionId)
        Diagnostics.shared.note("订阅 \(sessionId.prefix(8)) after=\(state.lastSequence)")
        subscribe(sessionId, after: state.lastSequence, retries: 1)
        armHistoryTimeout(sessionId)
        refreshStats(sessionId)
        refreshModels()
    }

    /// 订阅历史；`history_stalled` 这类失败自动再来一次（多半是回执慢或断了一下）。
    private func subscribe(_ sessionId: String, after: Int, retries: Int) {
        send("session.subscribe", [
            "sessionId": sessionId,
            "afterSequence": after,
        ], onOK: { [weak self] _ in
            Task { @MainActor in self?.historyBusy.remove(sessionId) }
        }, onFail: { [weak self] frame in
            Task { @MainActor in
                guard let self else { return }
                self.historyBusy.remove(sessionId)
                let code = frame.text("code") ?? ""
                if retries > 0, code == "history_stalled" {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    self.subscribe(sessionId, after: after, retries: retries - 1)
                } else if code == "history_cancelled" {
                    // 自己取消的那次，不弹窗也不重试
                } else {
                    self.notice = frame.text("phrase") ?? frame.text("message") ?? code
                }
            }
        })
    }

    /// 丢掉本地游标，从头订一次（诊断页和超时兜底都会用）。
    func forceResubscribe(_ sessionId: String) {
        historyBusy.insert(sessionId)
        lastSubscribe[sessionId] = Date()
        var state = history(sessionId)
        state.lastSequence = 0
        state.firstSequence = 0
        state.loaded = false
        historyBySession[sessionId] = state
        eventsBySession[sessionId] = []
        subscribe(sessionId, after: 0, retries: 2)
    }

    func loadEarlier() {
        guard let id = selectedSessionId else { return }
        var state = history(id)
        guard state.hasEarlier, !state.loadingEarlier else { return }
        state.loadingEarlier = true
        historyBySession[id] = state
        Diagnostics.shared.note("翻页 \(id.prefix(8)) before=\(max(1, state.firstSequence)) after=\(state.lastSequence)")
        // afterSequence 是这一页的「下界」（服务端叫 lower），不是「我已经有的游标」。
        // 传 lastSequence 会变成 sequence > last AND sequence < first，永远是空集。
        send("session.history", [
            "sessionId": id,
            "beforeSequence": max(1, state.firstSequence),
            "afterSequence": 0,
        ], onFail: { [weak self] frame in
            Task { @MainActor in
                self?.historyBySession[id]?.loadingEarlier = false
                self?.notice = frame.text("phrase") ?? frame.text("message") ?? frame.text("code")
            }
        })
    }

    // MARK: 发消息

    func sendMessage(_ text: String) {
        guard phase.isReady else {
            notice = "连接断了，先重连再发。"
            return
        }
        guard let id = selectedSessionId else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 16_000 else { return }
        send("message.send", ["sessionId": id, "text": trimmed, "scenario": "chat"])
    }

    func stopRun() {
        guard let session = activeSession, let run = session.activeRun else { return }
        send("run.cancel", ["sessionId": session.id, "runId": run.id])
    }

    func continueRun() {
        guard let id = selectedSessionId else { return }
        send("run.continue", ["sessionId": id])
    }

    /// 上一轮被停下或失败，可以「接着继续」。
    func canContinue(_ session: SessionInfo) -> Bool {
        guard session.activeRun == nil else { return false }
        for event in shown(session.id).reversed() where event.type == "run.status" {
            let status = event.payload.text("status") ?? ""
            return status == "cancelled" || status == "failed"
        }
        return false
    }

    func isRunning(_ session: SessionInfo) -> Bool {
        session.activeRun.map { $0.isAtWork } ?? false
    }

    // MARK: 审批

    func reply(approval: Item, allowed: Bool, answers: [String: String]? = nil, plan: [String: Any]? = nil) {
        guard let sessionId = selectedSessionId, let approvalId = approval.approvalId else { return }
        var body: [String: Any] = [
            "sessionId": sessionId,
            "runId": approval.runId,
            "approvalId": approvalId,
            "allowed": allowed,
        ]
        if let answers, !answers.isEmpty { body["answers"] = answers }
        if let plan { body["plan"] = plan }
        send("approval.reply", body, onFail: { [weak self] frame in
            Task { @MainActor in
                self?.notice = frame.text("phrase") ?? frame.text("message") ?? frame.text("code")
            }
        })
    }

    func hold(approval: Item) {
        guard let sessionId = selectedSessionId, let approvalId = approval.approvalId else { return }
        send("approval.hold", [
            "sessionId": sessionId,
            "runId": approval.runId,
            "approvalId": approvalId,
        ])
    }

    // MARK: 会话管理

    /// 新建会话：给了项目就在那台电脑的那个项目里运行；否则在服务端容器里运行。
    func createSession(title: String, project: ProjectInfo?) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = name.isEmpty ? Phrases.key("session:empty.title") : name
        let ok: (Frame) -> Void = { [weak self] frame in
            Task { @MainActor in
                if let id = frame.text("sessionId") { self?.open(sessionId: id) }
            }
        }
        let fail: (Frame) -> Void = { [weak self] frame in
            Task { @MainActor in
                self?.notice = frame.text("phrase") ?? frame.text("message") ?? frame.text("code")
            }
        }
        if let project {
            send("session.create", [
                "title": finalTitle,
                "projectPath": project.path,
                "deviceId": project.device.id,
            ], onOK: ok, onFail: fail)
        } else {
            send("server.session.create", ["title": finalTitle, "autoTitle": true], onOK: ok, onFail: fail)
        }
    }

    /// 在指定的文件夹（手机上任选的路径）里开一条会话。
    func createSession(title: String, path: String, deviceId: String) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = name.isEmpty ? Phrases.key("session:empty.title") : name
        send("session.create", [
            "title": finalTitle,
            "projectPath": path,
            "deviceId": deviceId,
        ], onOK: { [weak self] frame in
            Task { @MainActor in
                if let id = frame.text("sessionId") { self?.open(sessionId: id) }
            }
        }, onFail: { [weak self] frame in
            Task { @MainActor in
                self?.notice = frame.text("phrase") ?? frame.text("message") ?? frame.text("code")
            }
        })
    }

    func rename(_ session: SessionInfo, to title: String) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        send("session.rename", ["sessionId": session.id, "title": name])
    }

    func delete(_ session: SessionInfo) {
        send("session.delete", ["sessionId": session.id])
    }

    func setPermissionMode(_ session: SessionInfo, _ mode: String) {
        sendConfigure(session, ["permissionMode": mode])
    }

    /// `nil` 表示交回 Claude Code 的默认模型。
    func setModel(_ session: SessionInfo, _ model: String?) {
        var extra: [String: Any] = [:]
        extra["model"] = model.map { $0 as Any } ?? NSNull()
        sendConfigure(session, extra)
    }

    /// `nil` 表示交回默认推理强度。
    func setEffort(_ session: SessionInfo, _ effort: String?) {
        var extra: [String: Any] = [:]
        extra["effort"] = effort.map { $0 as Any } ?? NSNull()
        sendConfigure(session, extra)
    }

    private func sendConfigure(_ session: SessionInfo, _ extra: [String: Any]) {
        var body: [String: Any] = [
            "sessionId": session.id,
            "permissionMode": session.permissionMode,
        ]
        for (key, value) in extra { body[key] = value }
        send("session.configure", body, onFail: { [weak self] frame in
            Task { @MainActor in
                self?.notice = frame.text("phrase") ?? frame.text("message") ?? frame.text("code")
            }
        })
    }

    func compact() {
        guard let id = selectedSessionId else { return }
        send("session.compact", ["sessionId": id])
    }

    func mute(_ session: SessionInfo, muted: Bool) {
        send("session.mute", ["sessionId": session.id, "muted": muted])
    }

    /// 分叉：从这条会话复制出一条新的（需要直连模式）。
    func fork(_ session: SessionInfo) {
        let suffix = "（分叉）"
        var title = session.title
        if title.count + suffix.count > 120 { title = String(title.prefix(120 - suffix.count)) }
        title += suffix
        send("session.fork", [
            "sessionId": session.id,
            "title": title,
        ], onOK: { [weak self] frame in
            Task { @MainActor in
                if let id = frame.text("sessionId") { self?.open(sessionId: id) }
            }
        }, onFail: { [weak self] frame in
            Task { @MainActor in
                self?.notice = frame.text("phrase") ?? frame.text("message") ?? frame.text("code")
            }
        })
    }

    /// 把会话移到某个项目（可以在另一台在线电脑上）。
    func move(_ session: SessionInfo, to project: ProjectInfo) {
        send("session.move", [
            "sessionId": session.id,
            "projectPath": project.path,
            "deviceId": project.device.id,
        ], onFail: { [weak self] frame in
            Task { @MainActor in
                self?.notice = frame.text("phrase") ?? frame.text("message") ?? frame.text("code")
            }
        })
    }

    /// 导出成 Markdown：问答必带，过程按参数决定。
    func markdown(_ session: SessionInfo, includeWork: Bool) -> String {
        var lines: [String] = []
        lines.append("# \(session.title)")
        lines.append("")
        lines.append("- 项目：`\(session.projectPath)`")
        lines.append("- 设备：\(deviceName(session.device?.id))")
        lines.append("- 导出时间：\(Time.stamp(ISO.now()))")
        lines.append("")
        for turn in turns(session.id) {
            if let question = turn.question, !question.continued {
                lines.append("## 你")
                lines.append("")
                lines.append(question.text)
                lines.append("")
            }
            if includeWork {
                for step in turn.steps {
                    for item in step.items {
                        switch item.kind {
                        case .tool:
                            lines.append("> 工具 \(item.toolName)：`\(item.toolInput.prefix(400))`")
                        case .thinking:
                            lines.append("> 思考：\(item.text.prefix(400))")
                        default:
                            break
                        }
                    }
                }
            }
            if let answer = turn.answer {
                lines.append("## Claude")
                lines.append("")
                lines.append(answer.text)
                lines.append("")
            }
            for notice in turn.notices {
                lines.append("_\(notice.text)_")
                lines.append("")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// 写一份 Markdown 到临时目录，交给分享面板。
    func exportFile(_ session: SessionInfo, includeWork: Bool) -> URL? {
        let text = markdown(session, includeWork: includeWork)
        let name = session.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .prefix(60)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(name.isEmpty ? "session" : String(name))
            .appendingPathExtension("md")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            notice = error.localizedDescription
            return nil
        }
    }

    // MARK: 终端

    /// 开一个终端：服务端在会话所在的电脑上起 PTY，输出走这条连接。
    func openTerminal() {
        guard let session = activeSession else { return }
        guard desktopCommandsAvailable else {
            notice = "终端要用「服务凭据直连」方式。"
            return
        }
        guard session.activeRun == nil else {
            notice = "这个会话正在运行，等它结束再开终端。"
            return
        }
        terminal = TerminalState(sessionId: session.id)
        send("terminal.open", [
            "sessionId": session.id,
            "cols": 90,
            "rows": 40,
        ], onOK: { [weak self] _ in
            Task { @MainActor in self?.terminal?.requested = true }
        }, onFail: { [weak self] frame in
            Task { @MainActor in
                self?.notice = frame.text("phrase") ?? frame.text("message") ?? frame.text("code")
                self?.terminal = nil
            }
        })
    }

    func closeTerminal() {
        if let terminal, let id = terminal.terminalId {
            send("terminal.close", ["sessionId": terminal.sessionId, "terminalId": id])
        }
        terminal = nil
    }

    /// 输入一行命令（自动补回车）。
    func terminalInput(_ text: String) {
        guard let terminal, let id = terminal.terminalId, terminal.alive else { return }
        sendRaw([
            "type": "terminal.input",
            "sessionId": terminal.sessionId,
            "terminalId": id,
            "data": text + "\r",
        ])
    }

    /// 原样发一串字节（方向键、Esc、Ctrl-C 之类）。
    func terminalSend(_ sequence: String) {
        guard let terminal, let id = terminal.terminalId, terminal.alive else { return }
        sendRaw([
            "type": "terminal.input",
            "sessionId": terminal.sessionId,
            "terminalId": id,
            "data": sequence,
        ])
    }

    func terminalResize(cols: Int, rows: Int) {
        guard let terminal, let id = terminal.terminalId, terminal.alive else { return }
        sendRaw([
            "type": "terminal.resize",
            "sessionId": terminal.sessionId,
            "terminalId": id,
            "cols": max(20, min(400, cols)),
            "rows": max(5, min(160, rows)),
        ])
    }

    func clearTerminalOutput() {
        terminal?.text = ""
    }

    // MARK: 文件面板

    /// 文件面板能不能用：直连模式、服务端给了 files、并且拿到了通道密钥。
    var filesAvailable: Bool {
        mode == .service && filesState != nil && !tunnelSecret.isEmpty
    }

    /// 打开文件面板（`server` 或某台设备的 ID）。
    func openFiles(target: String) {
        guard filesAvailable, let endpoint, let url = endpoint.serviceSocketURL else {
            notice = "文件面板要用「服务凭据直连」方式，并且服务端要支持（0.3.17 起）。"
            return
        }
        files.start(url: url, connectionId: tunnelConnectionId, secret: tunnelSecret,
                    pin: net.delegate.pin, target: target)
    }

    /// 只看某条会话的工作目录：目标就是那台电脑，路径就是 projectPath。
    func openFiles(for session: SessionInfo) {
        guard filesAvailable, let endpoint, let url = endpoint.serviceSocketURL else {
            notice = "文件要用「服务凭据直连」，并且服务端支持文件面板（0.3.17 起）。"
            return
        }
        let target = (session.device?.id == serverDeviceId || session.device == nil)
            ? "server" : (session.device?.id ?? "server")
        files.reset()
        files.start(url: url, connectionId: tunnelConnectionId, secret: tunnelSecret,
                    pin: net.delegate.pin, target: target)
        files.wantedPath = Self.remotePath(session.projectPath)
    }

    /// Windows 路径转成 SFTP 服务器认的写法（/d/work/x）。
    static func remotePath(_ path: String) -> String {
        var base = path
        if base.count >= 2, base[base.index(base.startIndex, offsetBy: 1)] == ":" {
            let drive = base.prefix(1).lowercased()
            base = "/" + drive + base.dropFirst(2).replacingOccurrences(of: "\\", with: "/")
        }
        return base.replacingOccurrences(of: "\\", with: "/")
    }

    func closeFiles() {
        files.close()
    }

    // MARK: 退出

    func signOut(forgetCredential: Bool) async {
        if mode == .web, let endpoint, !cookie.isEmpty {
            await net.logout(endpoint, cookie: cookie)
        }
        Prefs.cookie = nil
        if forgetCredential { Prefs.credential = nil }
        disconnect()
    }
}
