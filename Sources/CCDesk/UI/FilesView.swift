import QuickLook
import SwiftUI

/// 文件面板：服务端的文件，以及每台在线电脑上的文件。
/// 底层是 `files.attach` 那条连接上的 SSH + SFTP，所以只能在直连模式下用。
struct FilesView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var session: FilesSession
    var lockTarget = false
    @Environment(\.dismiss) private var dismiss

    @State private var target = "server"
    @State private var shareURL: URL?
    @State private var showLog = false
    @State private var previewURL: URL?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                targetPicker
                Divider()
                content
            }
            .navigationTitle("文件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Phrases.key("common:close")) {
                        app.closeFiles()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            session.refresh()
                        } label: {
                            Label("刷新", systemImage: "arrow.clockwise")
                        }
                        Button {
                            if let home = app.filesState?.home, target == "server" {
                                Task { await session.list(home) }
                            }
                        } label: {
                            Label("回到主目录", systemImage: "house")
                        }
                        Button {
                            Task {
                                if let url = await session.zipDirectory() { shareURL = url }
                            }
                        } label: {
                            Label(session.zipping ? "正在打包…" : "打包成 zip", systemImage: "archivebox")
                        }
                        .disabled(session.zipping || session.entries.isEmpty)
                        Button {
                            showLog = true
                        } label: {
                            Label("握手日志", systemImage: "text.alignleft")
                        }
                        Button {
                            app.openFiles(target: target)
                        } label: {
                            Label("重连文件通道", systemImage: "arrow.triangle.2.circlepath")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
                if let shareURL { ShareSheet(items: [shareURL]) }
            }
            .quickLookPreview($previewURL)
            .sheet(isPresented: $showLog) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(session.log.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(.caption2, design: .monospaced))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding()
                    }
                    .navigationTitle("握手日志")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(Phrases.key("common:close")) { showLog = false }
                        }
                    }
                }
            }
        }
    }

    // MARK: 目标与路径

    private var targetPicker: some View {
        VStack(spacing: 8) {
            if !lockTarget {
                Picker("位置", selection: $target) {
                    Text(Phrases.key("common:device.server")).tag("server")
                    ForEach(app.devices.filter { !$0.isServer }) { device in
                        Text(device.name).tag(device.id)
                    }
                }
                .pickerStyle(.menu)
                .onChange(of: target) { _, value in
                    app.openFiles(target: value)
                }
            }

            HStack(spacing: 8) {
                Button {
                    session.up()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(!session.canGoUp)

                Text(session.path.isEmpty ? "/" : session.path)
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 8)
    }

    // MARK: 列表

    @ViewBuilder
    private var content: some View {
        Group {
            if session.stage == .failed {
                VStack(spacing: 12) {
                    EmptyHint(title: "打不开", detail: session.error, systemImage: "exclamationmark.triangle")
                    Button("看握手日志") { showLog = true }
                        .buttonStyle(.bordered)
                }
            } else if session.entries.isEmpty && session.busy {
                EmptyHint(title: "正在读取目录", detail: session.stage.label, systemImage: "network")
            } else if session.entries.isEmpty {
                EmptyHint(title: "这个目录是空的", detail: nil, systemImage: "folder")
            } else {
                List {
                    ForEach(session.entries) { entry in
                        Button {
                            if entry.isDirectory {
                                Task { await session.list(entry.path) }
                            } else {
                                Task {
                                    if let url = await session.download(entry) {
                                        shareURL = url
                                        previewURL = url
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: entry.isDirectory ? "folder.fill" : icon(entry.name))
                                    .foregroundStyle(entry.isDirectory ? Theme.accent : .secondary)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.name).font(.body).lineLimit(1)
                                    HStack(spacing: 6) {
                                        if !entry.isDirectory { Text(size(entry.size)) }
                                        if let modified = entry.modified { Text(Time.stamp(ISOString(modified))) }
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if session.downloading == entry.name {
                                    ProgressView().controlSize(.small)
                                } else if entry.isDirectory {
                                    Image(systemName: "chevron.right")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                } else {
                                    Image(systemName: "arrow.down.circle")
                                        .foregroundStyle(Theme.accent)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listStyle(.plain)
                .overlay(alignment: .top) {
                    if session.busy {
                        ProgressView().padding(6)
                    }
                }
            }
        }
    }

    private func icon(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.hasSuffix(".zip") || lower.hasSuffix(".tar") || lower.hasSuffix(".gz") { return "archivebox" }
        if lower.hasSuffix(".png") || lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") { return "photo" }
        if lower.hasSuffix(".md") || lower.hasSuffix(".txt") || lower.hasSuffix(".log") { return "doc.text" }
        if lower.hasSuffix(".json") || lower.hasSuffix(".yml") || lower.hasSuffix(".yaml") { return "curlybraces" }
        if lower.hasSuffix(".swift") || lower.hasSuffix(".ts") || lower.hasSuffix(".js") || lower.hasSuffix(".py") {
            return "chevron.left.forwardslash.chevron.right"
        }
        return "doc"
    }

    private func size(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(bytes))
    }

    private func ISOString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
