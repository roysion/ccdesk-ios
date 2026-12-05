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
    @State private var busy = false
    @State private var error: String?
    @State private var advanced = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("连接方式", selection: $mode) {
                        Text("服务凭据直连").tag(ConnectionMode.service)
                        Text("浏览器访问").tag(ConnectionMode.web)
                    }
                    .pickerStyle(.segmented)
                    Text(mode == .service
                         ? "用安装服务端时打印的服务凭据连接 /ws。不需要开启浏览器访问。"
                         : "用桌面客户端「设置 → 浏览器访问」开启的入口登录，再连它的 WebSocket。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("服务器") {
                    TextField("https://desk.example.com:8787", text: $address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Text("带协议和端口；如果把浏览器的访问路径设成了 /desk，就写成 https://域名:8787/desk。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("凭据") {
                    SecureField("服务凭据", text: $credential)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if mode == .web {
                        TextField("两步验证码（开了才需要）", text: $totp)
                            .keyboardType(.numberPad)
                            .textInputAutocapitalization(.never)
                    }
                    Toggle("记住凭据", isOn: $remember)
                }

                Section {
                    DisclosureGroup("高级", isExpanded: $advanced) {
                        TextField("证书指纹（可选）", text: $fingerprint)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.footnote, design: .monospaced))
                        Text("自签部署时填安装汇总里打印的 SHA-256 指纹，冒号可有可无。留空则按系统信任链校验；首次连接不通时会把观察到的指纹摆出来让你确认。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        TextField("Origin 头（可选）", text: $origin)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.footnote, design: .monospaced))
                        Text("只在「浏览器访问」方式下用。服务端要求 Origin 与它由 Host 算出的来源一字不差；经反向代理或端口映射时自动推算的值可能不对，这时手填例如 https://desk.example.com。握手失败会自动改用服务凭据直连。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        LabeledContent("协议版本", value: "由服务器 /health 自动读取")
                            .font(.footnote)
                    }
                }

                if let error {
                    Section {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(Theme.danger)
                    }
                }

                Section {
                    Button {
                        Task { await submit() }
                    } label: {
                        HStack {
                            Spacer()
                            if busy {
                                ProgressView().controlSize(.small)
                                Text(connectingText).padding(.leading, 8)
                            } else {
                                Text("连接").bold()
                            }
                            Spacer()
                        }
                    }
                    .disabled(busy || address.isEmpty || credential.isEmpty)
                }
            }
            .navigationTitle("CC Desk")
            .onAppear(perform: load)
        }
    }

    private var connectingText: String {
        if case .connecting(let text) = app.phase { return text }
        return "正在连接"
    }

    private func load() {
        if address.isEmpty { address = app.prefs.value.address }
        if fingerprint.isEmpty { fingerprint = app.prefs.value.fingerprint }
        if origin.isEmpty { origin = app.prefs.value.originOverride }
        if credential.isEmpty, let saved = Prefs.credential { credential = saved }
    }

    private func submit() async {
        busy = true
        error = nil

        app.prefs.value.mode = mode
        app.prefs.value.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        app.prefs.value.fingerprint = fingerprint.trimmingCharacters(in: .whitespacesAndNewlines)
        app.prefs.value.originOverride = origin.trimmingCharacters(in: .whitespacesAndNewlines)
        if remember { Prefs.credential = credential }
        app.prefs.value.webPrefixHint = app.prefs.value.address

        await app.connect(mode: mode, address: app.prefs.value.address, credential: credential, totp: totp)

        // 握手是异步的：等一小会儿，把结果直接说清楚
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
