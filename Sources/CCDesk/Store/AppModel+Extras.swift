import Foundation
import SwiftUI

/// 离线队列、定时任务、用量、附件上传、通知动作：都挂在 AppModel 上，放这里免得主文件太长。
extension AppModel {
    // MARK: 离线队列

    func enqueue(_ text: String, sessionId: String) {
        guard queued.count < 20 else { return }
        queued.append(QueuedMessage(sessionId: sessionId, text: text))
        prefs.value.lastSessionID = sessionId
        notice = "连接断了，已排队，重连后自动发出。"
    }

    func flushQueue() {
        guard phase.isReady, !queued.isEmpty else { return }
        let pending = queued
        queued = []
        for message in pending {
            let target = sessions.contains { $0.id == message.sessionId }
                ? message.sessionId
                : (selectedSessionId ?? sessions.first?.id)
            guard let target else { continue }
            send("message.send", ["sessionId": target, "text": message.text, "scenario": "chat"])
        }
    }

    // MARK: 语音

    func toggleVoice(_ apply: @escaping (String) -> Void) {
        voice.toggle(prefs.value.voiceLocale, onText: apply)
    }

    var voiceRecording: Bool { voice.recording }

    // MARK: 锁屏 / 灵动岛

    func syncLiveActivity(_ session: SessionInfo) {
        let run = session.activeRun
        let waiting = run?.status == "awaiting_approval"
        RunActivity.sync(
            sessionId: session.id,
            title: session.title,
            status: waitText(run),
            detail: projectName(session),
            waiting: waiting,
            running: run != nil
        )
    }

    private func waitText(_ run: RunRef?) -> String {
        guard let run else { return "已结束" }
        if run.status == "awaiting_approval" {
            return run.waiting == "question" ? "在等你回答" : "在等你审批"
        }
        if run.waiting == "background" { return "后台任务" }
        return "运行中"
    }

    // MARK: 从别的 App 分享进来

    func handleIncoming(_ url: URL) {
        guard url.scheme == "ccdesk" else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let text = items.first(where: { $0.name == "text" })?.value, !text.isEmpty else { return }
        PendingIntentText.value = text
        if phase.isReady { consumeIntentText() }
    }

    // MARK: Siri / 快捷指令

    func consumeIntentText() {
        guard let text = PendingIntentText.value, !text.isEmpty else { return }
        PendingIntentText.value = nil
        if let id = selectedSessionId ?? sessions.first?.id {
            open(sessionId: id)
            send("message.send", ["sessionId": id, "text": text, "scenario": "chat"])
        } else {
            enqueue(text, sessionId: selectedSessionId ?? "")
        }
    }

    // MARK: 通知上的允许/拒绝

    func applyPendingNotification() {
        guard let answer = NotificationRouter.shared.pending else { return }
        NotificationRouter.shared.pending = nil
        guard sessions.contains(where: { $0.id == answer.sessionId }) else { return }
        open(sessionId: answer.sessionId)
        send("approval.reply", [
            "sessionId": answer.sessionId,
            "runId": answer.runId,
            "approvalId": answer.approvalId,
            "allowed": answer.allowed,
        ])
    }

    // MARK: 定时任务

    func startSchedules() {
        guard !schedules.items.isEmpty else { return }
        schedules.startTimer { [weak self] in
            guard let self else { return }
            for schedule in self.schedules.due() {
                self.send("message.send", [
                    "sessionId": schedule.sessionId,
                    "text": schedule.prompt,
                    "scenario": "chat",
                ], onFail: { [weak self] frame in
                    Task { @MainActor in
                        self?.notice = frame.text("phrase") ?? frame.text("message")
                    }
                })
                self.schedules.markFired(schedule.id, at: Date())
            }
        }
    }

    func addSchedule(session: SessionInfo, prompt: String, hour: Int, minute: Int) {
        schedules.add(Schedule(sessionId: session.id, sessionTitle: session.title,
                               prompt: prompt, hour: hour, minute: minute))
        startSchedules()
    }

    // MARK: 用量

    func refreshUsage(days: Int = 7) {
        let calendar = Calendar.current
        let to = Date()
        let from = calendar.date(byAdding: .day, value: -days, to: to) ?? to
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        send("usage.query", [
            "from": formatter.string(from: from),
            "to": formatter.string(from: to),
            "limit": 100,
            "bucketMinutes": days <= 2 ? 60 : 1440,
            "offsetMinutes": TimeZone.current.secondsFromGMT() / 60,
        ])
    }

    // MARK: 示例说明（CLAUDE.md）

    func loadInstructions() {
        send("instructions.get", onOK: { [weak self] frame in
            Task { @MainActor in
                self?.instructionsText = frame.text("text") ?? ""
                self?.instructionsVersion = frame.text("version") ?? ""
            }
        }, onFail: { [weak self] frame in
            Task { @MainActor in
                self?.notice = frame.text("phrase") ?? frame.text("message") ?? frame.text("code")
            }
        })
    }

    func saveInstructions(_ text: String) {
        send("instructions.update", [
            "text": text,
            "version": instructionsVersion,
        ], onOK: { [weak self] frame in
            Task { @MainActor in
                self?.instructionsText = frame.text("text") ?? text
                self?.instructionsVersion = frame.text("version") ?? ""
                self?.notice = "已保存。"
            }
        }, onFail: { [weak self] frame in
            Task { @MainActor in
                self?.notice = frame.text("phrase") ?? frame.text("message") ?? "保存失败"
            }
        })
    }

    // MARK: CLI 设置

    func loadCliSettings() {
        send("settings.get", onOK: { [weak self] frame in
            Task { @MainActor in self?.cliSettings = frame["values"] ?? .null }
        }, onFail: { [weak self] frame in
            Task { @MainActor in
                self?.notice = frame.text("phrase") ?? frame.text("message") ?? frame.text("code")
            }
        })
    }

    func updateCliSetting(_ key: String, _ value: Any?) {
        send("settings.update", [
            "values": [key: value ?? NSNull()],
        ], onOK: { [weak self] _ in
            Task { @MainActor in self?.loadCliSettings() }
        }, onFail: { [weak self] frame in
            Task { @MainActor in
                self?.notice = frame.text("phrase") ?? frame.text("message") ?? frame.text("code")
            }
        })
    }

    // MARK: 插件

    func setPlugin(_ id: String, enabled: Bool) {
        send("plugin.enable", ["id": id, "enabled": enabled])
    }

    // MARK: 文件通道自检

    /// 文件通道现在的状态，给诊断页和提示用。
    var filesDiagnosis: String {
        guard filesAvailable else {
            return mode == .service
                ? "服务端没给 files（0.3.17 起才有）或通道密钥还没到"
                : "文件面板要用「服务凭据直连」"
        }
        let stage = files.stage.rawValue
        let error = files.error ?? ""
        return "可用 · 阶段 \(stage) \(error)"
    }

    // MARK: 安装插件

    /// 把插件文件传到服务端的 plugins 目录（`ready.files.dataDir` + `/plugins`）。
    func installPlugin(_ data: Data, name: String) async -> Bool {
        guard filesAvailable, let endpoint, let url = endpoint.serviceSocketURL,
              let dataDir = filesState?.dataDir else {
            notice = "装插件要用「服务凭据直连」，并且服务端支持文件面板。"
            return false
        }
        let directory = dataDir.hasSuffix("/") ? dataDir + "plugins" : dataDir + "/plugins"
        let remotePath = directory + "/" + name
        let client = FilesSession()
        client.start(url: url, connectionId: tunnelConnectionId, secret: tunnelSecret,
                     pin: net.delegate.pin, target: "server")
        defer { client.close() }
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if client.stage == .ready { break }
            if client.stage == .failed { notice = client.error; return false }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        guard client.stage == .ready else { notice = "文件通道没建立起来。"; return false }
        do {
            try await client.ensureDirectory(directory)
            try await client.upload(to: remotePath, data: data)
            notice = "已装到服务端：\(remotePath)。服务端下次扫描插件时生效。"
            return true
        } catch {
            notice = error.localizedDescription
            return false
        }
    }

    // MARK: 附件上传（走文件面板那条 SSH/SFTP）

    /// 把一段数据传到会话所在电脑的项目目录下 `.ccdesk-uploads/`，返回远端路径。
    func uploadAttachment(_ data: Data, name: String, session: SessionInfo) async -> String? {
        guard filesAvailable, let endpoint, let url = endpoint.serviceSocketURL else {
            notice = "附件要用「服务凭据直连」，并且服务端支持文件面板。"
            return nil
        }
        let target = session.device?.id == serverDeviceId || session.device == nil ? "server" : (session.device?.id ?? "server")
        let remoteDirectory = Self.remoteDirectory(session.projectPath, name: ".ccdesk-uploads")
        let remotePath = remoteDirectory + (remoteDirectory.hasSuffix("/") ? "" : "/") + name

        let sessionClient = FilesSession()
        sessionClient.start(url: url, connectionId: tunnelConnectionId, secret: tunnelSecret,
                            pin: net.delegate.pin, target: target)
        defer { sessionClient.close() }

        // 等握手 + SFTP 就绪（最多 20 秒）
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if sessionClient.stage == .ready { break }
            if sessionClient.stage == .failed {
                notice = sessionClient.error
                return nil
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        guard sessionClient.stage == .ready else {
            notice = "文件通道没建立起来，附件没发出去。"
            return nil
        }
        do {
            try await sessionClient.ensureDirectory(remoteDirectory)
            try await sessionClient.upload(to: remotePath, data: data)
            return remotePath
        } catch {
            notice = error.localizedDescription
            return nil
        }
    }

    /// Windows 盘符路径转成 SFTP 服务器认的写法（Git 的 sftp-server 用 `/c/...`）。
    static func remoteDirectory(_ projectPath: String, name: String) -> String {
        var base = projectPath
        if base.count >= 2, base[base.index(base.startIndex, offsetBy: 1)] == ":" {
            let drive = base.prefix(1).lowercased()
            let rest = base.dropFirst(2).replacingOccurrences(of: "\\", with: "/")
            base = "/" + drive + rest
        }
        base = base.replacingOccurrences(of: "\\", with: "/")
        if base.hasSuffix("/") { base.removeLast() }
        return base + "/" + name
    }
}
