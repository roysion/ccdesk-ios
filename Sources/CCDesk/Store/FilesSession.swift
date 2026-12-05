import Foundation

struct FilesState {
    var server: Bool
    var home: String
    var dataDir: String
    var protected: Bool
    var claude: String?

    init?(_ value: JSONValue?) {
        guard let value else { return nil }
        self.server = value.bool("server") ?? false
        self.home = value.text("home") ?? "/"
        self.dataDir = value.text("dataDir") ?? "/"
        self.protected = value.bool("protected") ?? false
        self.claude = value.text("claude")
    }
}

/// 文件面板的一条会话：一条 WebSocket（`files.attach`）+ 它上面的 SSH + SFTP。
@MainActor
final class FilesSession: ObservableObject {
    enum Stage: String {
        case idle, connecting, handshake, listing, ready, failed

        var label: String {
            switch self {
            case .idle: return "未连接"
            case .connecting: return "正在连接"
            case .handshake: return "正在握手"
            case .listing: return "正在读取目录"
            case .ready: return "已就绪"
            case .failed: return "失败"
            }
        }
    }

    @Published private(set) var stage: Stage = .idle
    @Published private(set) var entries: [SFTPEntry] = []
    @Published private(set) var path = ""
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published private(set) var log: [String] = []
    @Published private(set) var target = "server"
    @Published private(set) var downloading: String?

    private var socket: RawSocket?
    private var ssh: SSHClient?
    private var sftp: SFTPClient?
    private var delegate: NetDelegate?

    var canGoUp: Bool { path != "/" && !path.isEmpty }

    func connect(url: URL, connectionId: String, secret: String, delegate: NetDelegate) {
        close()
        self.delegate = delegate
        stage = .connecting
        error = nil
        log = []
        let raw = RawSocket(delegate: delegate)
        socket = raw
        raw.onOpened = { [weak self] in
            // 首帧必须是 files.attach，之后这条连接上就是裸字节
            raw.send(text: Self.json([
                "type": "files.attach",
                "connectionId": connectionId,
                "secret": secret,
            ]))
            self?.startSSH()
        }
        raw.onBytes = { [weak self] data in
            self?.ssh?.receive(data)
        }
        raw.onClosed = { [weak self] code, reason in
            guard let self else { return }
            if self.stage != .failed {
                self.fail("连接断开（\(code)）\(reason)")
            }
        }
        raw.open(url)
    }

    private func startSSH() {
        stage = .handshake
        let client = SSHClient(sink: { [weak self] data in
            self?.socket?.send(data)
        })
        ssh = client
        client.onLog = { [weak self] text in
            self?.log.append(text)
            if self?.log.count ?? 0 > 40 { self?.log.removeFirst() }
        }
        client.onClose = { [weak self] reason in
            self?.fail(reason)
        }
        client.onBytes = { [weak self] data in
            self?.sftp?.receive(data)
        }
        let sftpClient = SFTPClient(send: { [weak client] bytes in
            client?.send(data: bytes)
        })
        sftp = sftpClient
    }

    /// SSH 与 SFTP 就绪后再列目录。
    func open(target targetID: String) async {
        guard let ssh, let sftp else { return }
        busy = true
        defer { busy = false }
        do {
            if !sftp.ready {
                try await ssh.requestSFTP(target: targetID)
                try await sftp.start()
            }
            self.target = targetID
            let root = try await sftp.realpath(".")
            path = root
            entries = try await sftp.list(root)
            stage = .ready
            error = nil
        } catch {
            fail(error.localizedDescription)
        }
    }

    func list(_ newPath: String) async {
        guard let sftp else { return }
        busy = true
        defer { busy = false }
        do {
            entries = try await sftp.list(newPath)
            path = newPath
            stage = .ready
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func up() {
        guard canGoUp else { return }
        Task { await list(SFTPClient.parent(path)) }
    }

    func refresh() {
        guard !path.isEmpty else { return }
        Task { await list(path) }
    }

    func download(_ entry: SFTPEntry) async -> URL? {
        guard let sftp else { return nil }
        downloading = entry.name
        defer { downloading = nil }
        do {
            let data = try await sftp.read(entry.path)
            let name = entry.name.replacingOccurrences(of: "/", with: "-")
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try data.write(to: url)
            return url
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    func close() {
        socket?.close()
        socket = nil
        ssh = nil
        sftp = nil
        stage = .idle
        entries = []
        path = ""
    }

    /// 换一个目标：同一条会话对象，重新连一遍（视图因此不用换对象）。
    func reset() {
        close()
        sftp = nil
        error = nil
        log = []
        busy = false
        downloading = nil
    }

    private func fail(_ text: String) {
        stage = .failed
        error = text
    }

    private static func json(_ body: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: body),
              let text = String(data: data, encoding: .utf8)
        else { return "{}" }
        return text
    }
}
