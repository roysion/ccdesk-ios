import UIKit
import UniformTypeIdentifiers

/// 从别的 App 分享一段文字/链接过来：转成 `ccdesk://send?text=` 交给主 App。
/// 主 App 没接住时退回剪贴板，至少不会丢。
final class ShareViewController: UIViewController {
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        collect()
    }

    private func collect() {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            complete()
            return
        }
        let providers = items.flatMap { $0.attachments ?? [] }
        guard !providers.isEmpty else { complete(); return }
        var collected: String = ""
        let group = DispatchGroup()
        for provider in providers {
            let plain = UTType.plainText.identifier
            let url = UTType.url.identifier
            let identifier: String
            if provider.hasItemConformingToTypeIdentifier(plain) {
                identifier = plain
            } else if provider.hasItemConformingToTypeIdentifier(url) {
                identifier = url
            } else {
                continue
            }
            group.enter()
            provider.loadItem(forTypeIdentifier: identifier, options: nil) { item, _ in
                if let text = item as? String {
                    collected += (collected.isEmpty ? "" : "\n") + text
                } else if let value = item as? URL {
                    collected += (collected.isEmpty ? "" : "\n") + value.absoluteString
                } else if let data = item as? Data {
                    collected += (collected.isEmpty ? "" : "\n") + String(decoding: data, as: UTF8.self)
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            self?.deliver(collected)
        }
    }

    private func deliver(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            complete()
            return
        }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        if let url = URL(string: "ccdesk://send?text=" + encoded) {
            extensionContext?.open(url) { _ in
                UIPasteboard.general.string = trimmed
                self.complete()
            }
        } else {
            UIPasteboard.general.string = trimmed
            complete()
        }
    }

    private func complete() {
        extensionContext?.completeRequest(returningItems: nil)
    }
}
