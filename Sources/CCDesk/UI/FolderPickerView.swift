import SwiftUI

/// 在手机上挑一个文件夹：走文件面板那条 SFTP，选中的路径可以直接变成会话的项目目录。
struct FolderPickerView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss

    var onPick: (String, String) -> Void

    @State private var target = "server"
    @State private var session: FilesSession?
    @State private var problem: String?
    @State private var manual = ""
    @State private var typing = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                Divider()
                list
            }
            .navigationTitle("选择文件夹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Phrases.key("common:cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("用这个") {
                        guard let session, !session.path.isEmpty else { return }
                        onPick(session.path, deviceId)
                        dismiss()
                    }
                    .disabled(session?.path.isEmpty ?? true)
                }
            }
            .onAppear { start() }
            .onDisappear { session?.close() }
        }
    }

    private var deviceId: String {
        target == "server" ? app.serverDeviceId : target
    }

    private var header: some View {
        VStack(spacing: 8) {
            Picker("位置", selection: $target) {
                Text(Phrases.key("common:device.server")).tag("server")
                ForEach(app.devices.filter { !$0.isServer }) { device in
                    Text(device.name).tag(device.id)
                }
            }
            .pickerStyle(.menu)
            .onChange(of: target) { _, value in start(value) }

            HStack(spacing: 8) {
                Button {
                    session?.up()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(!(session?.canGoUp ?? false))
                Text(session?.path ?? "/")
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var list: some View {
        if let problem {
            VStack(spacing: 14) {
                EmptyHint(title: "浏览不了", detail: problem, systemImage: "exclamationmark.triangle")
                TextField("直接填路径，例如 /srv/app", text: $manual)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.caption, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 24)
                Button("用这个路径") {
                    let path = manual.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !path.isEmpty else { return }
                    onPick(path, deviceId)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(manual.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } else if let session {
            if session.stage == .failed {
                EmptyHint(title: "打不开这个位置", detail: session.error, systemImage: "exclamationmark.triangle")
            } else if session.entries.isEmpty {
                EmptyHint(title: session.busy ? "正在读取" : "空目录",
                          detail: nil, systemImage: "folder")
            } else {
                List(session.entries) { entry in
                    if entry.isDirectory {
                        Button {
                            Task { await session.list(entry.path) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "folder.fill").foregroundStyle(Theme.accent)
                                Text(entry.name).lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        } else {
            EmptyHint(title: "正在连接", detail: nil, systemImage: "network")
        }
    }

    private func start(_ newTarget: String? = nil) {
        guard let endpoint = app.endpoint, let url = endpoint.serviceSocketURL else {
            problem = "还没连上服务端。"
            return
        }
        guard app.filesAvailable else {
            problem = "自选文件夹要「服务凭据直连」，并且服务端支持文件面板（0.3.17 起）。"
            return
        }
        problem = nil
        let chosen = newTarget ?? target
        let client = FilesSession()
        session = client
        client.start(url: url, connectionId: app.tunnelConnectionId, secret: app.tunnelSecret,
                     pin: app.net.delegate.pin, target: chosen)
    }
}
