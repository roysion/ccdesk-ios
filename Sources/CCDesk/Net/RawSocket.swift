import Foundation

/// 二进制 WebSocket：文件面板那条连接上跑的是裸字节（SSH），不是 JSON。
/// 每条连接自带一个 TLS 代理：证书固定按这条连接算，回调不会和控制连接串。
@MainActor
final class RawSocket: NSObject {
    private var session: URLSession!
    private var task: URLSessionWebSocketTask?
    private var closing = false
    private let delegate = NetDelegate()

    var onBytes: ((Data) -> Void)?
    var onOpened: (() -> Void)?
    var onClosed: ((Int, String) -> Void)?

    init(pin: String?) {
        super.init()
        delegate.pin = pin
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 20
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    func open(_ url: URL) {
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
        let socket = session.webSocketTask(with: url)
        socket.maximumMessageSize = 8 * 1024 * 1024
        task = socket
        socket.resume()
        receive()
    }

    func send(_ data: Data) {
        guard let task else { return }
        task.send(.data(data)) { _ in }
    }

    /// 文本帧：服务端只接受文本帧来解析 `files.attach`，二进制会被判成 invalid_json 并 4002 关掉。
    func sendText(_ text: String) {
        guard let task else { return }
        task.send(.string(text)) { _ in }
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
                    case .data(let data):
                        self.onBytes?(data)
                    case .string(let text):
                        if let data = text.data(using: .utf8) { self.onBytes?(data) }
                    @unknown default:
                        break
                    }
                    self.receive()
                }
            }
        }
    }
}
