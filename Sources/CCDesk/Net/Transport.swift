import Foundation

enum NetError: LocalizedError {
    case badAddress
    case certificate(fingerprint: String)
    case transport(String)
    case status(Int, String)
    case payload(String)

    var errorDescription: String? {
        switch self {
        case .badAddress:
            return "服务地址不对。形如 https://desk.example.com:8787，需要带协议。"
        case .certificate(let fingerprint):
            return "证书和保存的指纹不一致。\n服务器当前的指纹：\n\(NetDelegate.pretty(fingerprint))"
        case .transport(let text):
            return text
        case .status(let code, let text):
            return text.isEmpty ? "服务器返回 \(code)。" : "服务器返回 \(code)：\(text)"
        case .payload(let text):
            return text
        }
    }
}

/// 一条连接用到的网络设施：一个带证书校验的 URLSession，加上 WebSocket 的发送与接收。
@MainActor
final class Net {
    let delegate = NetDelegate()
    private(set) lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 25
        configuration.timeoutIntervalForResource = 60
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }()

    private var task: URLSessionWebSocketTask?
    private var closing = false
    var onFrame: ((Frame) -> Void)?
    var onOpened: (() -> Void)?
    var onClosed: ((Int, String) -> Void)?

    var isOpen: Bool { task != nil }

    // MARK: HTTP

    /// `/health`：确认地址、证书，并读出服务端协议版本。
    func preflight(_ endpoint: Endpoint) async throws -> (version: Int, adapter: String) {
        guard let url = endpoint.healthURL else { throw NetError.badAddress }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        let (data, response) = try await load(request)
        guard let http = response as? HTTPURLResponse else { throw NetError.payload("没有收到 HTTP 响应。") }
        guard http.statusCode == 200 else {
            throw NetError.status(http.statusCode, "这个地址上没有 CC Desk Tunnel 服务。")
        }
        let json = JSONValue.parse(data) ?? .null
        guard let version = json.int("protocolVersion") else {
            throw NetError.payload("/health 没有给出协议版本，地址可能不是服务端。")
        }
        return (version, json.text("adapter") ?? "")
    }

    /// 浏览器入口的登录。成功后返回 `Cookie` 头里要用的那一对。
    func login(_ endpoint: Endpoint, password: String, code: String) async throws -> String {
        guard let url = endpoint.loginURL else { throw NetError.badAddress }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(endpoint.originHeader, forHTTPHeaderField: "Origin")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var body: [String: Any] = ["password": password]
        let trimmed = code.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { body["code"] = trimmed }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await load(request)
        guard let http = response as? HTTPURLResponse else { throw NetError.payload("没有收到 HTTP 响应。") }
        let json = JSONValue.parse(data) ?? .null
        guard http.statusCode == 200 else {
            let text = json.text("error") ?? json.text("phrase") ?? ""
            if http.statusCode == 403 {
                throw NetError.payload("服务端拒绝了这次请求（来源校验）。请确认地址与你部署时使用的域名一致。")
            }
            if http.statusCode == 429 {
                throw NetError.payload("登录失败次数太多，请稍后再试。")
            }
            throw NetError.status(http.statusCode, text)
        }
        guard json.bool("authenticated") == true else {
            throw NetError.payload("登录没有得到有效的会话。")
        }
        let cookie = http.value(forHTTPHeaderField: "Set-Cookie") ?? ""
        guard let pair = cookie.split(separator: ";").first.map(String.init), pair.contains("=") else {
            throw NetError.payload("登录成功，但没有拿到 Cookie。服务端版本可能太旧。")
        }
        return pair
    }

    /// 现有 Cookie 还有效吗。
    func cookieState(_ endpoint: Endpoint, cookie: String) async -> JSONValue? {
        guard let url = endpoint.sessionURL else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(endpoint.originHeader, forHTTPHeaderField: "Origin")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        guard let (data, response) = try? await load(request),
              let http = response as? HTTPURLResponse, http.statusCode == 200
        else { return nil }
        return JSONValue.parse(data)
    }

    func logout(_ endpoint: Endpoint, cookie: String) async {
        guard let url = endpoint.logoutURL else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(endpoint.originHeader, forHTTPHeaderField: "Origin")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        _ = try? await load(request)
    }

    private func load(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let host = request.url?.host ?? ""
        let port = request.url?.port.map { ":\($0)" } ?? ""
        let target = host.isEmpty ? "服务器" : "\(host)\(port)"
        do {
            return try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .serverCertificateUntrusted, .secureConnectionFailed, .serverCertificateHasBadDate,
                 .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .cancelled:
                if let observed = lastObservedFingerprint, observed != delegate.pin {
                    throw NetError.certificate(fingerprint: observed)
                }
                throw NetError.transport("TLS 没有通过校验：\(error.localizedDescription)")
            case .cannotFindHost, .dnsLookupFailed:
                throw NetError.transport("找不到主机 \(target)。\n检查地址拼写；内网域名要在同一网络里或用 IP；地址里只能有一个 scheme（https:// 或 wss://，写了 wss 也可以）。")
            case .cannotConnectToHost:
                throw NetError.transport("连不上 \(target)：端口没监听，或被防火墙/安全组拦了。")
            case .timedOut:
                throw NetError.transport("连接 \(target) 超时：地址通但没回应，检查端口和代理。")
            case .notConnectedToInternet, .networkConnectionLost:
                throw NetError.transport("网络不可用：\(error.localizedDescription)")
            case .appTransportSecurityRequiresSecureConnection:
                throw NetError.transport("系统不允许明文 HTTP。用 https:// 或 wss:// 的地址。")
            default:
                throw NetError.transport("\(target)：\(error.localizedDescription)")
            }
        } catch {
            throw NetError.transport(error.localizedDescription)
        }
    }

    private(set) var lastObservedFingerprint: String?

    func watchCertificate() {
        delegate.onObserved = { [weak self] fingerprint in
            Task { @MainActor in self?.lastObservedFingerprint = fingerprint }
        }
    }

    // MARK: WebSocket

    func open(_ url: URL, headers: [String: String]) {
        close()
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        closing = false
        delegate.onWebSocketOpen = { [weak self] in
            Task { @MainActor in self?.onOpened?() }
        }
        delegate.onWebSocketClose = { [weak self] code, reason in
            Task { @MainActor in
                guard let self else { return }
                self.task = nil
                if self.closing { return }
                self.onClosed?(Int(code.rawValue), reason)
            }
        }
        let socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = 16 * 1024 * 1024
        task = socket
        socket.resume()
        receive()
    }

    func send(text: String) {
        guard let task else { return }
        task.send(.string(text)) { _ in }
    }

    func send(object: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8)
        else { return }
        send(text: text)
    }

    func close() {
        closing = true
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    private func receive() {
        guard let task else { return }
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .failure(let error):
                    self.task = nil
                    if self.closing { return }
                    self.onClosed?(-1, error.localizedDescription)
                case .success(let message):
                    switch message {
                    case .string(let text):
                        if let frame = Frame.parse(text) { self.onFrame?(frame) }
                    case .data(let data):
                        if let frame = Frame.parse(String(decoding: data, as: UTF8.self)) { self.onFrame?(frame) }
                    @unknown default:
                        break
                    }
                    self.receive()
                }
            }
        }
    }
}
