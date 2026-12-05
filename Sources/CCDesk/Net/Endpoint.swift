import Foundation

/// 服务端地址拆出来的三样东西：来源（用于 `Origin` 头）、Web 入口前缀、以及各个入口 URL。
///
/// 用户填的可以是 `https://desk.example.com:8787`，也可以带上「浏览器访问」里设置的服务端访问路径，
/// 例如 `https://desk.example.com:8787/desk`。
struct Endpoint: Equatable {
    let origin: URL
    let prefix: String

    init?(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.lowercased().hasPrefix("http") { text = "https://" + text }
        guard let parts = URLComponents(string: text), let host = parts.host, !host.isEmpty else {
            return nil
        }
        var built = URLComponents()
        built.scheme = parts.scheme?.lowercased() == "http" ? "http" : "https"
        built.host = host
        // 默认端口不写进 origin，否则和服务端由 Host 头算出的来源对不上
        if let port = parts.port, !(built.scheme == "https" && port == 443), !(built.scheme == "http" && port == 80) {
            built.port = port
        }
        guard let origin = built.url else { return nil }
        let path = parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.origin = origin
        self.prefix = path.isEmpty ? "" : "/" + path
    }

    var originHeader: String { origin.absoluteString }

    /// `/health`，不受 Web 开关影响，用来确认地址、证书和协议版本。
    var healthURL: URL? { URL(string: origin.absoluteString + "/health") }

    func web(_ suffix: String) -> URL? { URL(string: origin.absoluteString + prefix + suffix) }

    var loginURL: URL? { web("/api/login") }
    var sessionURL: URL? { web("/api/session") }
    var logoutURL: URL? { web("/api/logout") }

    /// 浏览器访问的 WebSocket 入口。
    var webSocketURL: URL? {
        guard var text = URL(string: origin.absoluteString + prefix + "/api/ws")?.absoluteString else { return nil }
        if text.hasPrefix("https://") { text = "wss://" + text.dropFirst("https://".count) }
        if text.hasPrefix("http://") { text = "ws://" + text.dropFirst("http://".count) }
        return URL(string: text)
    }

    /// 服务凭据直连的入口。
    var serviceSocketURL: URL? {
        guard var text = URL(string: origin.absoluteString + "/ws")?.absoluteString else { return nil }
        if text.hasPrefix("https://") { text = "wss://" + text.dropFirst("https://".count) }
        if text.hasPrefix("http://") { text = "ws://" + text.dropFirst("http://".count) }
        return URL(string: text)
    }
}

/// 连接方式。
enum ConnectionMode: String, Codable, CaseIterable {
    /// 用安装时打印的服务凭据直连 `/ws`。不需要开启浏览器访问。
    case service
    /// 用「设置 → 浏览器访问」开启的入口，先登录拿 Cookie，再连 `{prefix}/api/ws`。
    case web
}
