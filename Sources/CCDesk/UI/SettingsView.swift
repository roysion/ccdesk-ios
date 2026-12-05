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
            Section("连接") {
                LabeledContent("服务器", value: app.prefs.value.address)
                LabeledContent("方式", value: app.prefs.value.mode == .web ? "浏览器访问" : "服务凭据直连")
                LabeledContent("状态", value: statusText)
                if !app.serverVersion.isEmpty {
                    LabeledContent("服务端版本", value: app.serverVersion)
                }
                LabeledContent("协议版本", value: String(app.protocolVersion))
                if !app.adapter.isEmpty {
                    LabeledContent("适配器", value: app.adapter)
                }
            }

            Section("证书指纹") {
                TextField("SHA-256 指纹", text: $fingerprint)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("保存指纹并重连") {
                    app.prefs.value.fingerprint = fingerprint.trimmingCharacters(in: .whitespacesAndNewlines)
                    reconnect()
                }
                if let observed = app.lastObservedFingerprint {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("服务器当前的指纹")
                            .font(.caption)
                            .foregroundStyle(.secondary)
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
                Text("自签部署时，这串指纹来自服务器安装汇总或桌面客户端的连接信息。留空则按系统信任链校验。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("浏览器访问") {
                TextField("Origin 头（可选）", text: $origin)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.footnote, design: .monospaced))
                Button("保存并重连") {
                    app.prefs.value.originOverride = origin.trimmingCharacters(in: .whitespacesAndNewlines)
                    reconnect()
                }
                Text("服务端要求 Origin 与它由 Host 算出的来源一致；经反向代理、端口映射或只填了 IP 时，这里手填真实来源。握手失败会自动改用服务凭据直连。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("这台手机") {
                TextField("设备名称", text: $deviceName)
                Text("服务凭据直连时，服务端会把这台手机记成一台设备（名字就是上面这个），会话列表里能看到它；它不开执行通道，会话仍在服务端或其他电脑上执行。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("保存名称") {
                    app.prefs.value.deviceName = deviceName.isEmpty ? DeviceName.defaultValue : deviceName
                }
            }

            Section(Phrases.key("account:quota.openUsage")) {
                if app.quota.windows.isEmpty {
                    Text(Phrases.key(app.quota.error == nil ? "account:quota.none" : "account:quota.stale"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(app.quota.windows) { window in
                        QuotaRow(window: window)
                    }
                }
            }

            Section {
                Button("断开连接") {
                    app.disconnect()
                }
                Button(role: .destructive) {
                    confirmingSignOut = true
                } label: {
                    Text("退出并清除凭据")
                }
            } footer: {
                Text("退出会清掉这台手机上保存的服务凭据；服务端的会话与记录不受影响。")
            }

            Section("关于") {
                LabeledContent("客户端", value: "CC Desk for iOS 1.0")
                LabeledContent("协议", value: "cc-desk-tunnel 0.3.x")
                Text("这是 CC Desk Tunnel 的第三方 iOS 客户端，连的是你自己部署的服务端。手机不是执行端：它操作在线电脑上已有的会话，或在服务端容器里新建会话。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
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
                    Text("\(Int(used.rounded()))%")
                        .foregroundStyle(tint(for: used))
                } else {
                    Text(Phrases.key("account:quota.noUtilization"))
                        .foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
            if let used = window.utilization {
                ProgressView(value: min(max(used / 100, 0), 1))
                    .tint(tint(for: used))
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
            if let error = app.quota.error {
                Section {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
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
    }
}
