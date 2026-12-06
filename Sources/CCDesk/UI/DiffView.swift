import SwiftUI

/// 工具调用的产物卡片：`Edit`/`Write`/`MultiEdit` 渲染成 diff，其它保持原样。
struct DiffCard: View {
    let item: Item

    private struct Hunk: Identifiable {
        let id = UUID()
        let path: String
        let added: [String]
        let removed: [String]
        let context: [String]

        var isEmpty: Bool { added.isEmpty && removed.isEmpty && context.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(hunks) { hunk in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.text").font(.caption2)
                        Text(hunk.path.isEmpty ? item.toolName : (hunk.path as NSString).lastPathComponent)
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text("+\(hunk.added.count)").font(.caption2).foregroundStyle(.green)
                        Text("−\(hunk.removed.count)").font(.caption2).foregroundStyle(.red)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)

                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(hunk.removed.enumerated()), id: \.offset) { _, line in
                            line("-", line, Color.red, Color.red.opacity(0.12))
                        }
                        ForEach(Array(hunk.added.enumerated()), id: \.offset) { _, line in
                            line("+", line, .green, Color.green.opacity(0.12))
                        }
                        ForEach(Array(hunk.context.enumerated()), id: \.offset) { _, line in
                            line(" ", line, .secondary, Color.clear)
                        }
                    }
                    .padding(.bottom, 4)
                }
                .background(Theme.code, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private func line(_ marker: String, _ text: String, _ colour: Color, _ background: Color) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(marker).font(.system(.caption2, design: .monospaced)).foregroundStyle(colour)
            Text(text)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 1)
        .background(background)
    }

    private var hunks: [Hunk] {
        guard let payload = JSONValue.parse(item.toolInput) else { return [] }
        switch item.toolName {
        case "Write":
            let path = payload.text("file_path") ?? payload.text("notebook_path") ?? ""
            let content = payload.text("content") ?? payload.text("new_source") ?? ""
            return [Hunk(path: path, added: lines(content), removed: [], context: [])]
        case "Edit":
            let path = payload.text("file_path") ?? ""
            return [Hunk(path: path,
                         added: lines(payload.text("new_string")),
                         removed: lines(payload.text("old_string")),
                         context: [])]
        case "MultiEdit":
            let path = payload.text("file_path") ?? ""
            let edits = payload.list("edits") ?? []
            return edits.map { edit in
                Hunk(path: path,
                     added: lines(edit.text("new_string")),
                     removed: lines(edit.text("old_string")),
                     context: [])
            }
        default:
            return []
        }
    }

    private func lines(_ text: String?) -> [String] {
        guard let text, !text.isEmpty else { return [] }
        return text.components(separatedBy: "\n")
    }
}

/// 把工具行里的产物按其类型分派。
struct ArtifactCard: View {
    let item: Item

    var body: some View {
        switch item.toolName {
        case "Edit", "MultiEdit", "Write":
            DiffCard(item: item)
        default:
            EmptyView()
        }
    }
}
