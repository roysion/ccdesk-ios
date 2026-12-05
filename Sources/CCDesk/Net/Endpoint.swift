import Foundation

/// 服务端地址拆出来的东西：来源（用于 `Origin` 头）、Web 入口前缀、以及各个入口 URL。
///
/// 允许粘进来的写法：
/// - `https://desk.example.com:8787`
/// - `wss://desk.example.com:8787/ws`（桌面客户端的地址栏、文档里常见的就是这个）
/// - `http://192.168.1.10:8787`
/// - 光秃秃的 `desk.example.com:8787`
/// 尾部的 `/ws`、`/api/ws`、`/api` 会被忽略；`/desk` 这种访问路径会保留成前缀。
struct Endpoint: Equatable {
    let origin: URL
    let prefix: String

    /// 粘进来的原文里带的 scheme，用来在报错时把话说清楚。
    let inputScheme: String

    init?(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’ "))
        guard !text.isEmpty else { return nil }

        var secure = true
        var scheme = "https"
        if let marker = text.range(of: "://") {
            let given = String(text[text.startIndex..<marker.lowerBound]).lowercased()
            switch given {
            case "https", "wss":
                secure = true
                scheme = "https"
            case "http", "ws":
                secure = false
                scheme = "http"
            default:
                // 不认识的 scheme：按 https 处理，但把它原样记住，报错时提一句
                secure = true
                scheme = given
            }
            text = String(text[marker.upperBound...])
        }
        self.inputScheme = scheme

        // 去掉查询与锚点，再切路径
        if let cut = text.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            text = String(text[text.startIndex..<cut])
        }
        var pieces = text.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        // 尾部是 WebSocket 入口之类的路径片段，不属于访问路径
        while let last = pieces.last {
            let lower = last.lowercased()
            if lower == "ws" || lower == "api" || lower == "index.html" {
                pieces.removeLast()
            } else {
                break
            }
        }
        guard let authority = pieces.first, !authority.isEmpty else { return nil }
        let path = pieces.dropFirst().joined(separator: "/")

        var built = URLComponents()
        built.scheme = secure ? "https" : "http"

        if authority.hasPrefix("[") {
            // [2001:db8::1]:8787
            guard let close = authority.firstIndex(of: "]") else { return nil }
            built.host = String(authority[authority.index(after: authority.startIndex)..<close])
            let rest = authority[authority.index(after: close)...]
            if rest.hasPrefix(":"), let port = Int(rest.dropFirst()) { built.port = port }
        } else {
            let halves = authority.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            built.host = String(halves[0])
            if halves.count > 1, let port = Int(halves[1]) { built.port = port }
        }
        guard let host = built.host, !host.isEmpty, !host.contains(" ") else { return nil }
        // 默认端口不写进 origin，否则和服务端由 Host 头算出的来源对不上
        if built.port == 443 && secure { built.port = nil }
        if built.port == 80 && !secure { built.port = nil }
        guard let origin = built.url else { return nil }

        self.origin = origin
        self.prefix = path.isEmpty ? "" : "/" + path
    }

    var originHeader: String { origin.absoluteString }

    /// 人能看懂的一行：`desk.example.com:8787`。
    var display: String {
        guard let host = origin.host else { return origin.absoluteString }
        if let port = origin.port { return "\(host):\(port)" }
        return host
    }

    /// `/health`，不受 Web 开关影响，用来确认地址、证书和协议版本。
    var healthURL: URL? { URL(string: origin.absoluteString + "/health") }

    func web(_ suffix: String) -> URL? { URL(string: origin.absoluteString + prefix + suffix) }

    var loginURL: URL? { web("/api/login") }
    var sessionURL: URL? { web("/api/session") }
    var logoutURL: URL? { web("/api/logout") }

    /// 浏览器访问的 WebSocket 入口。
    var webSocketURL: URL? { socket(origin.absoluteString + prefix + "/api/ws") }

    /// 服务凭据直连的入口。
    var serviceSocketURL: URL? { socket(origin.absoluteString + "/ws") }

    private func socket(_ text: String) -> URL? {
        var value = text
        if value.hasPrefix("https://") { value = "wss://" + value.dropFirst("https://".count) }
        if value.hasPrefix("http://") { value = "ws://" + value.dropFirst("http://".count) }
        return URL(string: value)
    }
}

/// 连接方式。
enum ConnectionMode: String, Codable, CaseIterable {
    /// 用安装时打印的服务凭据直连 `/ws`。不需要开启浏览器访问。
    case service
    /// 用「设置 → 浏览器访问」开启的入口，先登录拿 Cookie，再连 `{prefix}/api/ws`。
    case web
}
