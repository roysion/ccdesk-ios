import SwiftUI
import UIKit

/// 可以逐字选择的文本：底层是 `UITextView`，所以有拖拽选择手柄和系统的「拷贝 / 全选 / 查询」菜单。
/// SwiftUI 的 `Text` 在滚动容器里做部分选择很不稳，正文一律走这里。
struct SelectableText: UIViewRepresentable {
    let attributed: NSAttributedString
    var selectable = true

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = selectable
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.dataDetectorTypes = []
        view.adjustsFontForContentSizeCategory = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.attributedText != attributed { view.attributedText = attributed }
        view.isSelectable = selectable
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(fitted.height))
    }
}

/// 正文的自定义字号倍率（设置在「外观 → 字号」里改）。
enum TextScale {
    static var factor: CGFloat = 1.0
}

enum MarkdownRenderer {
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let parsed = try? AttributedString(markdown: text, options: options) { return parsed }
        return AttributedString(text)
    }

    /// 行内 Markdown → 可选择的富文本，字体与颜色按参数统一铺一遍。
    static func attributed(_ text: String,
                           style: UIFont.TextStyle = .body,
                           monospaced: Bool = false,
                           colour: UIColor = .label) -> NSAttributedString {
        let base: NSAttributedString
        if monospaced {
            base = NSAttributedString(string: text)
        } else if let converted = try? NSAttributedString(MarkdownRenderer.inline(text)) {
            base = converted
        } else {
            base = NSAttributedString(string: text)
        }
        let pointSize = UIFont.preferredFont(forTextStyle: style).pointSize * TextScale.factor
        let font = monospaced
            ? UIFont.monospacedSystemFont(ofSize: pointSize, weight: .regular)
            : UIFont.systemFont(ofSize: pointSize)
        let result = NSMutableAttributedString(attributedString: base)
        let whole = NSRange(location: 0, length: result.length)
        result.addAttributes([.font: font, .foregroundColor: colour], range: whole)
        return result
    }
}

/// Markdown 正文：代码块单独成块，其余可以逐字选择。
struct MarkdownText: View {
    let text: String
    var style: UIFont.TextStyle = .body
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
                    SelectableText(attributed: MarkdownRenderer.attributed(
                        block.text,
                        style: style,
                        colour: secondary ? .secondaryLabel : .label
                    ))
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
            guard !buffer.isEmpty else { return }
            result.append(Block(id: result.count, code: nil, language: "", text: buffer.joined(separator: "\n")))
            buffer = []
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
}

/// 代码块：等宽、可横向滚动、可逐字选择。
struct CodeBlock: View {
    let code: String
    let language: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !language.isEmpty {
                Text(language).font(.caption2).foregroundStyle(.secondary)
            }
            SelectableText(attributed: MarkdownRenderer.attributed(
                code, style: .footnote, monospaced: true
            ))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.code, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// 工具输出：等宽、限高、可滚动、可逐字选择。
struct OutputBlock: View {
    let text: String
    var maxHeight: CGFloat = 220

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            SelectableText(attributed: MarkdownRenderer.attributed(text, style: .footnote, monospaced: true))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
        .frame(maxHeight: maxHeight)
        .background(Theme.code, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
