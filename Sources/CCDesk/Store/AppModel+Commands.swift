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
        let state = history(sessionId)
        send("session.subscribe", [
            "sessionId": sessionId,
            "afterSequence": state.lastSequence,
        ])
    }

    func loadEarlier() {
        guard let id = selectedSessionId else { return }
        var state = history(id)
        guard state.hasEarlier, !state.loadingEarlier else { return }
        state.loadingEarlier = true
        historyBySession[id] = state
        send("session.history", [
            "sessionId": id,
            "beforeSequence": max(1, state.firstSequence),
            "afterSequence": state.lastSequence,
        ])
    }

    // MARK: 发消息

    func sendMessage(_ text: String) {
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
