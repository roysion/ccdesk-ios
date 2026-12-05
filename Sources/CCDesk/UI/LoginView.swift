import SwiftUI

struct LoginView: View {
    @EnvironmentObject private var app: AppModel

    @State private var mode: ConnectionMode = .service
    @State private var address = ""
    @State private var credential = ""
    @State private var totp = ""
    @State private var fingerprint = ""
    @State private var origin = ""
    @State private var remember = true
    @State private var advanced = false
    @State private var busy = false
    @State private var probing = false
    @State private var probe: String?
    @State private var error: String?
    @FocusState private var focused: Field?
    @State private var autoTried = false

    private enum Field: Hashable { case address, credential, totp }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    hero
                    form
                    if let error { errorBox(error) }
                    connectButton
                    footnote
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 26)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .scrollDismissesKeyboard(.interactively)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                load()
                autoConnectIfPossible()
            }
        }
    }

    // MARK: 头

    private var hero: some View {
        VStack(spacing: 10) {
            Mark(size: 68)
            Text("CC Desk")
                .font(.largeTitle.weight(.semibold))
            Text("连到你自己服务器上的 Claude Code")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 8)
    }

    // MARK: 表单

    private var form: some View {
        VStack(spacing: 14) {
            Picker("连接方式", selection: $mode) {
                Text("服务凭据直连").tag(ConnectionMode.service)
                Text("浏览器访问").tag(ConnectionMode.web)
            }
            .pickerStyle(.segmented)
            .onChange(of: mode) { _, _ in probe = nil; error = nil }

            Card {
                VStack(alignment: .leading, spacing: 12) {
                    fieldTitle("服务器")
                    HStack(spacing: 8) {
                        TextField("https://desk.example.com:8787 或 wss://…/ws", text: $address)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focused, equals: .address)
                        Button {
                            Task { await runProbe() }
                        } label: {
                            if probing {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("检测").font(.footnote)
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(address.isEmpty || probing)
                    }
                    if let probe {
                        Text(probe)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text("地址可以直接粘桌面客户端里的那条 wss:// 链接，尾部的 /ws 会自动去掉。")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Text(mode == .service
                         ? "用安装服务端时打印的凭据连 /ws，不需要开启浏览器访问。"
                         : "用桌面端「设置 → 浏览器访问」开启的入口登录。")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }

            Card {
                VStack(alignment: .leading, spacing: 12) {
                    fieldTitle("服务凭据")
                    SecureField("安装服务端时打印的那串", text: $credential)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused, equals: .credential)
                    if mode == .web {
                        TextField("两步验证码（开了才需要）", text: $totp)
                            .keyboardType(.numberPad)
                            .textInputAutocapitalization(.never)
                            .focused($focused, equals: .totp)
                    }
                    Toggle("记住凭据（存在钥匙串）", isOn: $remember)
                        .font(.footnote)
                }
            }

            DisclosureGroup(isExpanded: $advanced) {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("证书指纹（可选）", text: $fingerprint)
                        .font(.system(.footnote, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Origin 头（可选，只在浏览器访问下用）", text: $origin)
                        .font(.system(.footnote, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Text("自签部署填安装汇总里的 SHA-256，冒号可有可无；不填就在首次连接时核对观察到的指纹。Origin 只在经代理或端口映射、自动推算不对时才需要。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 10)
            } label: {
                Text("高级").font(.footnote.weight(.medium))
            }
        }
    }

    private func fieldTitle(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
    }

    private func errorBox(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.warn)
            Text(text)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(Theme.warn.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var connectButton: some View {
        Button {
            Task { await submit() }
        } label: {
            HStack {
                Spacer()
                if busy {
                    ProgressView().tint(.white).controlSize(.small)
                    Text(connectingText).padding(.leading, 8).foregroundStyle(.white)
                } else {
                    Text("连接").font(.headline).foregroundStyle(.white)
                }
                Spacer()
            }
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(canConnect ? Theme.accent : Color.secondary.opacity(0.4))
            )
        }
        .buttonStyle(.plain)
        .disabled(!canConnect || busy)
    }

    private var footnote: some View {
        Text("手机只是屏幕：会话在服务端或你在线的那台电脑上跑，审批在这里点。")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .multilineTextAlignment(.center)
            .padding(.top, 4)
    }

    private var canConnect: Bool {
        !address.trimmingCharacters(in: .whitespaces).isEmpty
            && credential.trimmingCharacters(in: .whitespaces).count >= 8
    }

    private var connectingText: String {
        if case .connecting(let text) = app.phase { return text }
        return "正在连接"
    }

    // MARK: 动作

    private func load() {
        if address.isEmpty { address = app.prefs.value.address }
        if fingerprint.isEmpty { fingerprint = app.prefs.value.fingerprint }
        if origin.isEmpty { origin = app.prefs.value.originOverride }
        if credential.isEmpty, let saved = Prefs.credential { credential = saved }
        mode = app.prefs.value.mode
    }

    /// 有地址、有凭据、开了自动连接，就直接连，不让用户再点一次。
    private func autoConnectIfPossible() {
        guard !autoTried, app.prefs.value.autoConnect, app.phase == .idle else { return }
        guard !app.prefs.value.address.isEmpty, let saved = Prefs.credential, !saved.isEmpty else { return }
        autoTried = true
        credential = saved
        Task { await submit() }
    }

    private func runProbe() async {
        guard let endpoint = Endpoint(address.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            error = NetError.badAddress.localizedDescription
            return
        }
        probing = true
        error = nil
        probe = nil
        app.prefs.value.fingerprint = fingerprint.trimmingCharacters(in: .whitespacesAndNewlines)
        app.net.delegate.pin = NetDelegate.normalize(app.prefs.value.fingerprint)
        do {
            let health = try await app.net.preflight(endpoint)
            var line = "协议 v\(health.version) · \(health.adapter.isEmpty ? "未知适配器" : health.adapter)"
            if let observed = app.net.lastObservedFingerprint {
                line += "\n指纹 \(NetDelegate.pretty(observed))"
            }
            probe = line
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        probing = false
    }

    private func submit() async {
        busy = true
        error = nil
        app.prefs.value.mode = mode
        app.prefs.value.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        app.prefs.value.fingerprint = fingerprint.trimmingCharacters(in: .whitespacesAndNewlines)
        app.prefs.value.originOverride = origin.trimmingCharacters(in: .whitespacesAndNewlines)
        app.prefs.value.webPrefixHint = app.prefs.value.address
        if remember { Prefs.credential = credential }

        await app.connect(mode: mode, address: app.prefs.value.address, credential: credential, totp: totp)

        for _ in 0..<40 {
            if app.phase.isReady { break }
            if case .failed(let text) = app.phase { error = text; break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        if !app.phase.isReady, error == nil {
            error = "连接没有完成。浏览器访问需要先在桌面端「设置 → 浏览器访问」里开启；自签证书需要填对指纹。"
        }
        busy = false
    }
}
