import SwiftUI

/// 轻量的 Markdown：代码块单独成块，其余按行内语法渲染。
struct MarkdownText: View {
    let text: String
    var size: Font = .body
    var secondary = false

    private struct Block: Identifiable {
        let id: Int
        let code: String?
        let language: String
        let text: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks) { block in
                if let code = block.code {
                    CodeBlock(code: code, language: block.language)
                } else if !block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(attributed(block.text))
                        .font(size)
                        .foregroundStyle(secondary ? Color.secondary : Color.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var blocks: [Block] {
        var result: [Block] = []
        var buffer: [String] = []
        var code: [String] = []
        var inCode = false
        var language = ""

        func flush() {
            if !buffer.isEmpty {
                result.append(Block(id: result.count, code: nil, language: "", text: buffer.joined(separator: "\n")))
                buffer = []
            }
        }

        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("```") {
                if inCode {
                    result.append(Block(id: result.count, code: code.joined(separator: "\n"),
                                        language: language, text: ""))
                    code = []
                    language = ""
                    inCode = false
                } else {
                    flush()
                    language = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    inCode = true
                }
                continue
            }
            if inCode { code.append(line) } else { buffer.append(line) }
        }
        if inCode, !code.isEmpty {
            result.append(Block(id: result.count, code: code.joined(separator: "\n"), language: language, text: ""))
        }
        flush()
        return result
    }

    private func attributed(_ value: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let parsed = try? AttributedString(markdown: value, options: options) { return parsed }
        return AttributedString(value)
    }
}

struct CodeBlock: View {
    let code: String
    let language: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !language.isEmpty {
                Text(language)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.code, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// 可展开的长文本输出。
struct OutputBlock: View {
    let text: String
    var maxHeight: CGFloat = 220

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            Text(text)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
        .frame(maxHeight: maxHeight)
        .background(Theme.code, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
