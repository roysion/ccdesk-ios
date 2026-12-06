import Foundation

struct QueuedMessage: Identifiable {
    let id = UUID()
    let sessionId: String
    let text: String
}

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
///
/// 顺序必须是：连上 → 发 `files.attach` → 等 SSH 握手完（`onReady`）→ 设 `env` 目标 → 开 `sftp` → 列目录。
/// 之前把「设目标」放在握手前面，写进一个还没连上的 socket，于是报 `Socket 未连接`。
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
    @Published private(set) var zipping = false

    private var socket: RawSocket?
    private var ssh: SSHClient?
    private var sftp: SFTPClient?
    private var pending: (url: URL, connectionId: String, secret: String, pin: String?, target: String)?
    private var beginning = false
    /// 就绪后先打开这个目录（会话的文件视图用）。
    var wantedPath: String?
    private var received = 0

    var canGoUp: Bool { path != "/" && !path.isEmpty }

    // MARK: 连接

    func start(url: URL, connectionId: String, secret: String, pin: String?, target: String) {
        close()
        pending = (url, connectionId, secret, pin, target)
        self.target = target
        stage = .connecting
        error = nil
        log = []

        let raw = RawSocket(pin: pin)
        socket = raw
        raw.onOpened = { [weak self] in
            guard let self, let pending = self.pending else { return }
            let payload = Self.json([
                "type": "files.attach",
                "connectionId": pending.connectionId,
                "secret": pending.secret,
            ])
            self.log.append("通道已开，发 files.attach（connectionId \(pending.connectionId.prefix(8))…，密钥 \(pending.secret.count) 字符，文本帧）")
            Diagnostics.shared.note("文件：发 attach")
            raw.sendText(payload)
            self.beginSSH(over: raw)
        }
        raw.onBytes = { [weak self] data in
            guard let self else { return }
            if self.received == 0 {
                let head = String(decoding: data.prefix(32), as: UTF8.self)
                Diagnostics.shared.note("文件：收到首包 \(data.count)B「\(head)」")
            }
            self.received += data.count
            self.ssh?.receive(data)
        }
        raw.onClosed = { [weak self] code, reason in
            guard let self else { return }
            self.log.append("通道关闭：\(code) \(reason)")
            Diagnostics.shared.note("文件：关闭 \(code) \(reason)")
            if self.stage != .failed {
                let hint: String
                switch code {
                case 4004: hint = "服务端不认识这条通道密钥（先断开重连一次，让 tunnel.offer 重新下发）"
                case 4001: hint = "会话过期或被撤销"
                case 4003: hint = "服务端不接受这类帧"
                default: hint = reason.isEmpty ? "连接断开（\(code)）" : "连接断开（\(code)）\(reason)"
                }
                self.fail(hint)
            }
        }
        raw.open(url)
        let attempt = received
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, self.stage != .ready, self.stage != .failed else { return }
            guard self.received == attempt else { return }
            Diagnostics.shared.note("文件：3 秒无字节，重开连接")
            self.log.append("3 秒没收到服务端的 SSH 版本行，重开一次")
            self.start(url: url, connectionId: connectionId, secret: secret,
                       pin: pin, target: self.pending?.target ?? target)
        }
    }

    private func beginSSH(over raw: RawSocket) {
        stage = .handshake
        let client = SSHClient(sink: { [weak raw] data in
            raw?.send(data)
        })
        ssh = client
        client.onLog = { [weak self] text in
            guard let self else { return }
            self.log.append(text)
            if self.log.count > 60 { self.log.removeFirst() }
            Diagnostics.shared.note("SSH：\(text)")
        }
        client.onClose = { [weak self] reason in
            guard let self else { return }
            if self.stage != .failed { self.fail(reason) }
        }
        client.onBytes = { [weak self] data in
            self?.sftp?.receive(data)
        }
        client.onReady = { [weak self] in
            Task { @MainActor in await self?.beginSFTP() }
        }
        sftp = SFTPClient(send: { [weak client] bytes in
            client?.send(data: bytes)
        })
        // 先把版本行发出去，不等服务端 banner（attach 已经接受，这一步一定在 SSH 会话里）
        ssh?.sendIdentification()
    }

    /// SSH 握手完成后：设目标 → 开 sftp → 列一次目录。
    private func beginSFTP() async {
        guard !beginning, let ssh, let sftp, let pending else { return }
        beginning = true
        defer { beginning = false }
        stage = .listing
        busy = true
        defer { busy = false }
        do {
            try await ssh.requestSFTP(target: pending.target)
            try await sftp.start()
            let root = try await sftp.realpath(".")
            var start = root
            if let wanted = wantedPath, !wanted.isEmpty {
                // Windows 那边的 sftp-server 对路径形态挑得很：/d/x、d:/x、D:/x 都试一遍
                var candidates: [String] = [wanted]
                if wanted.hasPrefix("/"), wanted.count > 2 {
                    let slashDrive = String(wanted.prefix(2))          // "/d"
                    let rest = String(wanted.dropFirst(2))             // "/ccdesk/…"
                    let drive = String(slashDrive.dropFirst())         // "d"
                    candidates.append(drive + ":" + rest)
                    candidates.append(drive.uppercased() + ":" + rest)
                    candidates.append(slashDrive.uppercased() + rest)
                }
                for candidate in candidates {
                    // 用「能不能列出文件」验证，而不是 realpath：MSYS 的 realpath 会把 d: 当成 C:\d
                    if let listed = try? await sftp.list(candidate) {
                        entries = listed
                        path = candidate
                        stage = .ready
                        error = nil
                        busy = false
                        Diagnostics.shared.note("文件：路径 \(candidate) 可用，\(listed.count) 项")
                        return
                    }
                }
                Diagnostics.shared.note("文件：全部候选都列不出内容：\(wanted)")
            }
            path = start
            entries = try await sftp.list(start)
            stage = .ready
            error = nil
        } catch {
            fail(error.localizedDescription)
        }
    }

    // MARK: 目录操作

    func list(_ newPath: String) async {
        guard let sftp, sftp.ready else { return }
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

    func switchTarget(_ newTarget: String) {
        guard let pending else { return }
        start(url: pending.url, connectionId: pending.connectionId,
              secret: pending.secret, pin: pending.pin, target: newTarget)
    }

    func download(_ entry: SFTPEntry) async -> URL? {
        guard let sftp, sftp.ready else { return nil }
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

    func ensureDirectory(_ path: String) async throws {
        guard let sftp else { throw SFTPError.protocolError("文件通道还没就绪") }
        try await sftp.mkdir(path)
    }

    func upload(to path: String, data: Data) async throws {
        guard let sftp else { throw SFTPError.protocolError("文件通道还没就绪") }
        try await sftp.write(path, data: data)
    }

    /// 换目标时用：关掉旧连接并清空状态（视图持有的对象不变）。
    func reset() {
        close()
        wantedPath = nil
        sftp = nil
        ssh = nil
        received = 0
        error = nil
        log = []
        beginning = false
        stage = .idle
    }

    /// 把当前目录里的文件下载下来，在手机上打成一个 zip。
    func zipDirectory(maxFiles: Int = 300, maxBytes: Int = 60 * 1024 * 1024) async -> URL? {
        guard let sftp, sftp.ready, !path.isEmpty else { return nil }
        zipping = true
        defer { zipping = false }
        var files: [ZipWriter.Entry] = []
        var total = 0
        for entry in entries where !entry.isDirectory {
            if files.count >= maxFiles || total >= maxBytes { break }
            guard let data = try? await sftp.read(entry.path, maxBytes: maxBytes) else { continue }
            total += data.count
            files.append(ZipWriter.Entry(name: entry.name, data: data,
                                         modified: entry.modified ?? Date()))
        }
        guard !files.isEmpty else {
            error = "这个目录里没有可打包的文件。"
            return nil
        }
        let base = path.split(separator: "/").last.map(String.init) ?? "files"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(base)
            .appendingPathExtension("zip")
        do {
            try ZipWriter.write(files, to: url)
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
        busy = false
        downloading = nil
    }

    /// `/c:/d/x` 这种 MSYS 写法还原成 `/c/d/x`。
    static func normalise(_ path: String) -> String {
        if path.count >= 3, path.hasPrefix("/"), path[path.index(path.startIndex, offsetBy: 2)] == ":" {
            var copy = path
            copy.remove(at: copy.index(copy.startIndex, offsetBy: 2))
            return copy
        }
        return path
    }

    private func fail(_ text: String) {
        stage = .failed
        error = text
        busy = false
    }

    private static func json(_ body: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: body),
              let text = String(data: data, encoding: .utf8)
        else { return "{}" }
        return text
    }
}
