import Foundation
import SwiftUI

/// 就地诊断：把收到的帧、连接的开关、文件通道的每一步记下来，界面上能看、能复制。
@MainActor
final class Diagnostics: ObservableObject {
    static let shared = Diagnostics()

    @Published private(set) var lines: [String] = []
    @Published private(set) var counts: [String: Int] = [:]
    @Published private(set) var connected = false

    private let limit = 240

    func note(_ text: String) {
        let stamp = Self.clock.string(from: Date())
        lines.append("\(stamp) \(text)")
        if lines.count > limit { lines.removeFirst(lines.count - limit) }
    }

    func count(_ key: String) {
        counts[key, default: 0] += 1
        if counts.count > 80 { counts.removeAll() }
    }

    func clear() {
        lines = []
        counts = [:]
    }

    var report: String {
        var text = "== 计数 ==\n"
        for (key, value) in counts.sorted(by: { $0.key < $1.key }) {
            text += "\(key): \(value)\n"
        }
        text += "\n== 最近 \(lines.count) 条 ==\n"
        text += lines.joined(separator: "\n")
        return text
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()
}

struct DiagnosticsView: View {
    @EnvironmentObject private var app: AppModel
    @State private var share: String?

    @State private var shareURL: URL?
    private var diagnostics: Diagnostics { Diagnostics.shared }

    /// 把日志写成 txt，交给系统分享（存「文件」、发微信都行）。
    private func exportTxt() {
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ccdesk-log-\(stamp)")
            .appendingPathExtension("txt")
        let head = "CC Desk 诊断日志 \(Date())\n版本 \(Bundle.main.infoDictionary?[\"CFBundleShortVersionString\"] as? String ?? \"?\") (\(Bundle.main.infoDictionary?[\"CFBundleVersion\"] as? String ?? \"?\"))\n\n"
        try? (head + diagnostics.report).write(to: url, atomically: true, encoding: .utf8)
        shareURL = url
    }

    var body: some View {
        List {
            Section {
                InfoRow(title: "连接", value: app.phase.isReady ? "已就绪" : "未就绪")
                InfoRow(title: "会话", value: "\(app.sessions.count)")
                InfoRow(title: "设备", value: "\(app.devices.count)")
                InfoRow(title: "文件面板", value: app.filesAvailable ? "可用" : "不可用")
                InfoRow(title: "通道密钥", value: "\(app.tunnelSecret.count) 字符")
                InfoRow(title: "历史缓存条数", value: "\(app.history(app.selectedSessionId ?? "").lastSequence)")
            }
            Section("当前会话") {
                if let id = app.selectedSessionId {
                    InfoRow(title: "会话 ID", value: String(id.prefix(8)), mono: true)
                    InfoRow(title: "事件数", value: "\(app.events(id).count)")
                    InfoRow(title: "首/末 sequence", value: "\(app.history(id).firstSequence) / \(app.history(id).lastSequence)")
                    InfoRow(title: "更早还有", value: app.history(id).hasEarlier ? "是" : "否")
                    InfoRow(title: "在读取历史", value: app.isLoadingHistory(id) ? "是" : "否")
                    InfoRow(title: "回合数", value: "\(app.turns(id).count)")
                } else {
                    Text("没有选中会话").foregroundStyle(.secondary)
                }
            }
            Section("帧计数") {
                ForEach(diagnostics.counts.sorted(by: { $0.key < $1.key }), id: \.key) { key, value in
                    InfoRow(title: key, value: "\(value)")
                }
            }
            Section("日志") {
                ForEach(Array(diagnostics.lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle("诊断")
        .sheet(item: $shareURL) { url in
            ShareSheet(items: [url])
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("复制全部") { UIPasteboard.general.string = diagnostics.report }
                    Button("导出为 txt") { exportTxt() }
                    Button("清空") { diagnostics.clear() }
                    Button("重新订阅当前会话") {
                        if let id = app.selectedSessionId { app.forceResubscribe(id) }
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
            }
        }
    }
}
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

extension URL: Identifiable {
    public var id: String { absoluteString }
}