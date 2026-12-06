import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var fingerprint = ""
    @State private var origin = ""
    @State private var deviceName = ""
    @State private var confirmingSignOut = false

    var body: some View {
        Form {
            connectionSection
            securitySection
            syncSection
            appearanceSection
            voiceSection
            toolsSection
            quotaSection
            aboutSection
            exitSection
        }
        .navigationTitle("设置")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(Phrases.key("common:close")) { dismiss() }
            }
        }
        .confirmationDialog("退出并清除凭据？", isPresented: $confirmingSignOut, titleVisibility: .visible) {
            Button("退出", role: .destructive) {
                Task {
                    await app.signOut(forgetCredential: true)
                    dismiss()
                }
            }
            Button(Phrases.key("common:cancel"), role: .cancel) {}
        }
        .onAppear {
            fingerprint = app.prefs.value.fingerprint
            origin = app.prefs.value.originOverride
            deviceName = app.prefs.value.deviceName
        }
    }

    // MARK: 连接

    private var connectionSection: some View {
        Section {
            InfoRow(title: "服务器", value: app.prefs.value.address, mono: true)
            InfoRow(title: "方式", value: app.prefs.value.mode == .web ? "浏览器访问" : "服务凭据直连")
            HStack {
                Text("状态")
                Spacer()
                StatusDot(tone: app.phase.isReady ? .ok : .warn)
                Text(statusText).font(.footnote).foregroundStyle(.secondary)
            }
            if !app.serverVersion.isEmpty { InfoRow(title: "服务端版本", value: app.serverVersion) }
            InfoRow(title: "协议版本", value: String(app.protocolVersion))
            if !app.adapter.isEmpty { InfoRow(title: "适配器", value: app.adapter) }
            Button("重新连接") {
                Task {
                    await app.connect(
                        mode: app.prefs.value.mode,
                        address: app.prefs.value.address,
                        credential: Prefs.credential ?? "",
                        totp: ""
                    )
                }
            }
        } header: {
            Text("连接")
        } footer: {
            Text("这台手机是屏幕，不是执行端：会话在服务端或你在线的那台电脑上跑。")
        }
    }

    // MARK: 安全

    private var securitySection: some View {
        Section {
            TextField("证书指纹", text: $fingerprint)
                .font(.system(.footnote, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if let observed = app.lastObservedFingerprint {
                VStack(alignment: .leading, spacing: 4) {
                    Text("服务器当前的指纹").font(.caption).foregroundStyle(.secondary)
                    Text(NetDelegate.pretty(observed))
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                    Button("用这个指纹") {
                        fingerprint = observed
                        app.prefs.value.fingerprint = observed
                        reconnect()
                    }
                    .font(.caption)
                }
            }
            TextField("Origin 头（浏览器访问用）", text: $origin)
                .font(.system(.footnote, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("保存并重连") {
                app.prefs.value.fingerprint = fingerprint.trimmingCharacters(in: .whitespacesAndNewlines)
                app.prefs.value.originOverride = origin.trimmingCharacters(in: .whitespacesAndNewlines)
                reconnect()
            }
        } header: {
            Text("安全")
        } footer: {
            Text("自签部署填 SHA-256 指纹（冒号可有可无）。Origin 只在经代理或端口映射、自动推算不对时才需要；握手失败会自动改用直连。")
        }
    }

    // MARK: 实时同步

    private var syncSection: some View {
        Section {
            ForEach(app.devices) { device in
                let mine = device.id == app.prefs.value.deviceID
                HStack(spacing: 8) {
                    StatusDot(tone: mine ? .idle : (device.ready ? .ok : .warn))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.isServer ? Phrases.key("common:device.server")
                             : (mine ? "这台手机（只做屏幕）" : device.name))
                        Text(device.platform ?? "—")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(mine ? "不执行命令" : (device.ready ? Phrases.key("nav:online") : "已连接 · 执行通道未就绪"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)
            }
            Toggle("保持实时同步", isOn: Binding(
                get: { app.prefs.value.liveUpdates },
                set: { app.prefs.value.liveUpdates = $0 }
            ))
            Toggle("等你处理时提醒", isOn: Binding(
                get: { app.prefs.value.notifyApprovals },
                set: {
                    app.prefs.value.notifyApprovals = $0
                    Notifier.prepareIfNeeded($0)
                }
            ))
            Toggle("运行结束时提醒", isOn: Binding(
                get: { app.prefs.value.notifyRuns },
                set: { app.prefs.value.notifyRuns = $0 }
            ))
        } header: {
            Text("设备与实时同步")
        } footer: {
            Text("服务端会把别的电脑上的会话状态推给这里：谁在跑、谁在等你审批，列表上实时可见。提醒走系统通知，锁屏也看得到。")
        }
    }

    // MARK: 外观

    private var appearanceSection: some View {
        Section {
            TextField("这台手机的名字", text: $deviceName)
                .onSubmit { app.prefs.value.deviceName = deviceName.isEmpty ? DeviceName.defaultValue : deviceName }
            Toggle("显示思考摘要", isOn: Binding(
                get: { app.prefs.value.showThinking },
                set: { app.prefs.value.showThinking = $0 }
            ))
            Toggle("展开工具入参", isOn: Binding(
                get: { app.prefs.value.showToolInput },
                set: { app.prefs.value.showToolInput = $0 }
            ))
            Toggle("折叠中间过程", isOn: Binding(
                get: { app.prefs.value.compactTurns },
                set: { app.prefs.value.compactTurns = $0 }
            ))
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("字号")
                    Spacer()
                    Text(String(format: "%.1f×", app.prefs.value.fontScale))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Slider(value: Binding(
                    get: { app.prefs.value.fontScale },
                    set: {
                        app.prefs.value.fontScale = $0
                        TextScale.factor = CGFloat($0)
                    }
                ), in: 0.9...1.3, step: 0.05)
            }
        } header: {
            Text("外观")
        } footer: {
            Text("直连模式下服务端会把手机记成一台设备，名字就是这里填的。")
        }
    }

    // MARK: 语音与安全

    private var voiceSection: some View {
        Section {
            Toggle("进 App 用 Face ID", isOn: Binding(
                get: { app.prefs.value.appLock },
                set: {
                    app.prefs.value.appLock = $0
                    app.lock.configure($0)
                }
            ))
            Toggle("朗读回复", isOn: Binding(
                get: { app.prefs.value.speakReplies },
                set: { app.prefs.value.speakReplies = $0 }
            ))
            Picker("语音识别语言", selection: Binding(
                get: { app.prefs.value.voiceLocale },
                set: { app.prefs.value.voiceLocale = $0 }
            )) {
                Text("中文").tag("zh-CN")
                Text("English").tag("en-US")
                Text("日本語").tag("ja-JP")
            }
        } header: {
            Text("语音与安全")
        } footer: {
            Text("语音识别在本机做，不上传。Face ID 只锁界面，凭据仍在钥匙串里。")
        }
    }

    // MARK: 服务端侧的能力

    private var toolsSection: some View {
        Section {
            NavigationLink { SchedulesView() } label: { Label("定时任务", systemImage: "clock.arrow.circlepath") }
            NavigationLink { UsageView() } label: { Label("用量记录", systemImage: "chart.bar.xaxis") }
            NavigationLink { InstructionsView() } label: { Label("云端 CLAUDE.md", systemImage: "doc.plaintext") }
            NavigationLink { CliSettingsView() } label: { Label("Claude Code 设置", systemImage: "slider.horizontal.3") }
            NavigationLink { PluginsView() } label: { Label("插件", systemImage: "puzzlepiece") }
            NavigationLink { DiagnosticsView() } label: { Label("诊断与日志", systemImage: "stethoscope") }
        } header: {
            Text("服务端")
        } footer: {
            Text("这些改的都是服务端 Claude Code 自己的状态，影响那里所有的会话。")
        }
    }

    // MARK: 额度

    private var quotaSection: some View {
        Section {
            if app.quota.windows.isEmpty {
                Text(Phrases.key(app.quota.error == nil ? "account:quota.none" : "account:quota.stale"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(app.quota.windows) { window in
                    QuotaRow(window: window)
                }
            }
            if let error = app.quota.error {
                Text(error).font(.caption2).foregroundStyle(.secondary)
            }
        } header: {
            Text(Phrases.key("account:quota.openUsage"))
        }
    }

    private var aboutSection: some View {
        Section {
            InfoRow(title: "客户端", value: "CC Desk for iOS 1.1")
            InfoRow(title: "协议", value: "cc-desk-tunnel / 32")
            InfoRow(title: "会话数", value: String(app.sessions.count))
            InfoRow(title: "设备数", value: String(app.devices.count))
        } header: {
            Text("关于")
        } footer: {
            Text("第三方 iOS 客户端，连的是你自己部署的服务端。与 Anthropic 及 cc-desk-tunnel 作者无隶属关系。")
        }
    }

    private var exitSection: some View {
        Section {
            Button("断开连接") { app.disconnect() }
            Button(role: .destructive) {
                confirmingSignOut = true
            } label: {
                Text("退出并清除凭据")
            }
        } footer: {
            Text("退出只清掉这台手机上保存的凭据，服务端的会话与记录不受影响。")
        }
    }

    private var statusText: String {
        switch app.phase {
        case .ready: return "已连接"
        case .connecting(let text): return text
        case .failed(let text): return text
        case .idle: return "未连接"
        }
    }

    private func reconnect() {
        Task {
            await app.connect(
                mode: app.prefs.value.mode,
                address: app.prefs.value.address,
                credential: Prefs.credential ?? "",
                totp: ""
            )
        }
    }
}

struct QuotaRow: View {
    let window: RateWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(name)
                Spacer()
                if let used = window.utilization {
                    Text("\(Int(used.rounded()))%").foregroundStyle(tint(for: used))
                } else {
                    Text(Phrases.key("account:quota.noUtilization")).foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
            if let used = window.utilization {
                ProgressView(value: min(max(used / 100, 0), 1)).tint(tint(for: used))
            }
            if let resets = window.resetsAt, Time.parse(resets) != nil {
                Text(Phrases.key("account:quota.resets", ["time": Time.stamp(resets)]))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var name: String {
        let key = "account:quota.window.\(window.name)"
        return Phrases.has(key) ? Phrases.key(key) : window.name
    }

    private func tint(for used: Double) -> Color {
        if used >= 90 { return Theme.danger }
        if used >= 70 { return Theme.warn }
        return Theme.accent
    }
}

struct SessionStatsView: View {
    @EnvironmentObject private var app: AppModel
    let session: SessionInfo

    private var stats: SessionStats? { app.sessionStats[session.id] }

    var body: some View {
        List {
            if let stats {
                Section("会话") {
                    InfoRow(title: Phrases.key("account:stat.turns"), value: String(stats.turns))
                    InfoRow(title: Phrases.key("account:stat.requests"), value: String(stats.requests))
                    InfoRow(title: Phrases.key("account:stat.modelTime"),
                            value: Time.span(stats.modelMs))
                    if let ttft = stats.ttftMs {
                        InfoRow(title: Phrases.key("account:stat.ttft"), value: Time.span(ttft))
                    }
                    if let speed = stats.outputPerSecond, speed > 0 {
                        InfoRow(title: Phrases.key("account:stat.speed"),
                                value: String(format: "%.1f tok/s", speed))
                    }
                }
                Section(Phrases.key("account:stat.tokens")) {
                    InfoRow(title: Phrases.key("account:stat.total"),
                            value: fmt(stats.inputTokens + stats.outputTokens))
                    InfoRow(title: Phrases.key("session:stats.tokens") + " · 输入", value: fmt(stats.inputTokens))
                    InfoRow(title: Phrases.key("session:stats.tokens") + " · 输出", value: fmt(stats.outputTokens))
                    InfoRow(title: Phrases.key("account:usage.col.cacheRead"), value: fmt(stats.cacheReadTokens))
                    InfoRow(title: Phrases.key("account:usage.col.cacheWrite"), value: fmt(stats.cacheCreationTokens))
                    InfoRow(title: Phrases.key("account:stat.costShort"),
                            value: String(format: "$%.2f", stats.costUsd))
                }
                if let first = stats.firstRecordAt {
                    Section {
                        Text(Phrases.key("session:stats.since", ["date": Time.stamp(first)]))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在读取…").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle(Phrases.key("session:stats.session"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    app.refreshStats(session.id)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .onAppear { app.refreshStats(session.id) }
    }

    private func fmt(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? String(Int(value))
    }
}

struct QuotaView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        List {
            if app.quota.windows.isEmpty {
                Section {
                    Text(Phrases.key(app.quota.error == nil ? "account:quota.none" : "account:quota.stale"))
                        .foregroundStyle(.secondary)
                }
            } else {
                Section("订阅额度") {
                    ForEach(app.quota.windows) { window in
                        QuotaRow(window: window)
                    }
                }
            }
            if let measured = app.quota.measuredAt {
                Section {
                    Text(Phrases.key("account:quota.measured", ["time": Time.stamp(measured)]))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(Phrases.key("account:usageTitle"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    app.refreshQuota()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .onAppear { app.refreshQuota() }
    }
}
