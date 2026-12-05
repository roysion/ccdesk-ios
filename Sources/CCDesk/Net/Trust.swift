import CryptoKit
import Foundation
import Security

/// URLSession 的证书校验：给了指纹就只认那张叶子证书（自签部署），没给就交给系统。
///
/// 指纹算法与服务端打印、桌面端使用的一致：整张叶子证书 DER 编码的 SHA-256，64 个十六进制字符，
/// 冒号可有可无、大小写不敏感。
final class NetDelegate: NSObject, URLSessionWebSocketDelegate {
    var pin: String?
    var onObserved: ((String) -> Void)?
    var onWebSocketOpen: (() -> Void)?
    var onWebSocketClose: ((URLSessionWebSocketTask.CloseCode, String) -> Void)?

    static func normalize(_ text: String) -> String? {
        let value = text.replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: " ", with: "")
            .lowercased()
        guard value.count == 64, value.allSatisfy({ $0.isHexDigit }) else { return nil }
        return value
    }

    static func fingerprint(of trust: SecTrust) -> String? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first
        else { return nil }
        let der = SecCertificateCopyData(leaf) as Data
        return SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    /// 人看得懂的写法：每字节用冒号隔开，大写。
    static func pretty(_ fingerprint: String) -> String {
        stride(from: 0, to: fingerprint.count, by: 2).map { offset -> String in
            let start = fingerprint.index(fingerprint.startIndex, offsetBy: offset)
            let end = fingerprint.index(start, offsetBy: 2)
            return String(fingerprint[start..<end]).uppercased()
        }.joined(separator: ":")
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust
        else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let observed = NetDelegate.fingerprint(of: trust)
        if let observed { onObserved?(observed) }

        guard let pin else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        if let observed, observed == pin {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            // 证书换了：不继续，也不自动信任。界面会把观察到的指纹摆出来让用户决定。
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol name: String?
    ) {
        onWebSocketOpen?()
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        let text = reason.map { String(decoding: $0, as: UTF8.self) } ?? ""
        onWebSocketClose?(closeCode, text)
    }
}
