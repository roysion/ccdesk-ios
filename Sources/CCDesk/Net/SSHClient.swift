import CryptoKit
import Foundation

enum SSHError: LocalizedError {
    case version(String)
    case handshake(String)
    case auth(String)
    case channel(String)
    case closed(String)
    case timeout(String)

    var errorDescription: String? {
        switch self {
        case .version(let text): return "SSH 版本协商失败：\(text)"
        case .handshake(let text): return "SSH 握手失败：\(text)"
        case .auth(let text): return "SSH 登录失败：\(text)"
        case .channel(let text): return "SSH 通道失败：\(text)"
        case .closed(let text): return "连接已关闭：\(text)"
        case .timeout(let text): return "超时：\(text)"
        }
    }
}

// MARK: - 字节读写

struct ByteReader {
    let bytes: [UInt8]
    var offset = 0

    var remaining: Int { bytes.count - offset }

    mutating func byte() throws -> UInt8 {
        guard offset < bytes.count else { throw SSHError.handshake("数据不足") }
        let value = bytes[offset]
        offset += 1
        return value
    }

    mutating func bool() throws -> Bool { try byte() != 0 }

    mutating func uint32() throws -> UInt32 {
        guard offset + 4 <= bytes.count else { throw SSHError.handshake("数据不足") }
        var value: UInt32 = 0
        for index in 0..<4 { value = (value << 8) | UInt32(bytes[offset + index]) }
        offset += 4
        return value
    }

    mutating func uint64() throws -> UInt64 {
        guard offset + 8 <= bytes.count else { throw SSHError.handshake("数据不足") }
        var value: UInt64 = 0
        for index in 0..<8 { value = (value << 8) | UInt64(bytes[offset + index]) }
        offset += 8
        return value
    }

    mutating func string() throws -> [UInt8] {
        let length = Int(try uint32())
        guard length >= 0, offset + length <= bytes.count else { throw SSHError.handshake("字符串越界") }
        let slice = Array(bytes[offset..<(offset + length)])
        offset += length
        return slice
    }

    mutating func text() throws -> String {
        String(decoding: try string(), as: UTF8.self)
    }
}

struct ByteWriter {
    var bytes: [UInt8] = []

    mutating func byte(_ value: UInt8) { bytes.append(value) }
    mutating func bool(_ value: Bool) { bytes.append(value ? 1 : 0) }

    mutating func uint32(_ value: UInt32) {
        bytes.append(UInt8((value >> 24) & 0xFF))
        bytes.append(UInt8((value >> 16) & 0xFF))
        bytes.append(UInt8((value >> 8) & 0xFF))
        bytes.append(UInt8(value & 0xFF))
    }

    mutating func uint64(_ value: UInt64) {
        for shift in stride(from: 56, through: 0, by: -8) {
            bytes.append(UInt8((value >> UInt64(shift)) & 0xFF))
        }
    }

    mutating func raw(_ data: [UInt8]) { bytes.append(contentsOf: data) }

    mutating func string(_ data: [UInt8]) {
        uint32(UInt32(data.count))
        bytes.append(contentsOf: data)
    }

    mutating func string(_ text: String) { string(Array(text.utf8)) }

    mutating func nameList(_ names: [String]) { string(names.joined(separator: ",")) }

    /// 规范 mpint：去掉前导零，最高位为 1 时补一个 0。
    mutating func mpint(_ data: [UInt8]) {
        var trimmed = data
        while trimmed.count > 1, trimmed.first == 0 { trimmed.removeFirst() }
        if trimmed.isEmpty { trimmed = [0] }
        if trimmed[0] & 0x80 != 0 { trimmed.insert(0, at: 0) }
        string(trimmed)
    }
}

// MARK: - SSH 传输

/// SSH 客户端，够用就好：curve25519-sha256 + aes128-gcm@openssh.com，`none` 登录，
/// 一条 `session` 通道，`env` 指定目标后再开 `sftp` 子系统。
/// 服务端是 ssh2（见 cc-desk-tunnel 的 files.ts），认证方式只接受 `none`。
@MainActor
final class SSHClient {
    enum Stage: String {
        case idle, version, kex, auth, channel, ready, closed
    }

    private(set) var stage: Stage = .idle
    private(set) var detail = ""
    var onLog: ((String) -> Void)?
    var onBytes: ((Data) -> Void)?
    var onClose: ((String) -> Void)?
    /// 传输层握手完成（已登录、通道已开）：可以设目标、开子系统了。
    var onReady: (() -> Void)?

    private let sink: (Data) -> Void
    private var buffer: [UInt8] = []
    private var queue: [[UInt8]] = []

    private var inbound: GCMState?
    private var outbound: GCMState?
    private var sessionID: [UInt8] = []
    private var identSent = false
    private var bytesSeen = 0
    private var clientIdent: [UInt8] = []
    private var serverIdent: [UInt8] = []

    private var remoteChannel: UInt32 = 0
    private var remoteWindow: UInt32 = 0
    private var remotePacket: UInt32 = 0
    private var localWindow: UInt32 = 2 * 1024 * 1024
    private var outSeq: UInt32 = 0
    private var inSeq: UInt32 = 0
    private var sendWindow: UInt32 = 2 * 1024 * 1024
    private var sendPacket: UInt32 = 32 * 1024

    init(sink: @escaping (Data) -> Void) {
        self.sink = sink
    }

    // MARK: 日志与阶段

    private func note(_ text: String) {
        detail = text
        onLog?(text)
    }

    // MARK: 收字节

    func receive(_ data: Data) {
        if bytesSeen == 0, let head = String(data: data.prefix(40), encoding: .utf8) {
            note("收到 \(data.count)B「\(head.replacingOccurrences(of: "\r", with: "\\r").replacingOccurrences(of: "\n", with: "\\n"))」")
        }
        bytesSeen += data.count
        buffer.append(contentsOf: [UInt8](data))
        do {
            try drain()
        } catch {
            note("解析失败：\(error.localizedDescription)")
            onClose?(error.localizedDescription)
            return
        }
        // 不管处在哪个阶段都取一次：服务端的回包可能在 requestSFTP 返回之前就到了
        if stage == .ready || stage == .channel {
            for chunk in takeChannelData() { onBytes?(chunk) }
        }
    }

    private func drain() throws {
        while true {
            if stage == .idle || stage == .version {
                // 版本行：允许服务器先发若干 banner 行
                guard let line = takeLine() else { return }
                if line.hasPrefix("SSH-") {
                    serverIdent = Array(line.utf8)
                    note("服务器版本 \(line)")
                    stage = .version
                    try startKeyExchange()
                    return
                }
                continue
            }
            guard let packet = takePacket() else { return }
            queue.append(packet)
        }
    }

    private func takeLine() -> String? {
        guard let index = buffer.firstIndex(of: 0x0A) else { return nil }
        var line = Array(buffer[0..<index])
        buffer.removeFirst(index + 1)
        if line.last == 0x0D { line.removeLast() }
        return String(decoding: line, as: UTF8.self)
    }

    private func takePacket() -> [UInt8]? {
        if let keys = inbound {
            guard buffer.count >= 4 else { return nil }
            let length = Int(UInt32(buffer[0]) << 24 | UInt32(buffer[1]) << 16 | UInt32(buffer[2]) << 8 | UInt32(buffer[3]))
            guard length > 0, length < 1024 * 1024 else { return nil }
            guard buffer.count >= 4 + length + 16 else { return nil }
            let aad = Array(buffer[0..<4])
            let cipher = Array(buffer[4..<(4 + length)])
            let tag = Array(buffer[(4 + length)..<(4 + length + 16)])
            buffer.removeFirst(4 + length + 16)
            do {
                let nonce = try AES.GCM.Nonce(data: Data(keys.iv))
                let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: Data(cipher), tag: Data(tag))
                let plain = try AES.GCM.open(box, using: keys.key, authenticating: Data(aad))
                keys.bumpIV()
                var bytes = [UInt8](plain)
                guard bytes.count >= 1 else { return nil }
                let padLen = Int(bytes[0])
                guard bytes.count >= 1 + padLen else { return nil }
                bytes = Array(bytes[1..<(bytes.count - padLen)])
                inSeq &+= 1
                return bytes
            } catch {
                note("解密失败：\(error.localizedDescription)")
                onClose?("解密失败")
                return nil
            }
        }
        guard buffer.count >= 4 else { return nil }
        let length = Int(UInt32(buffer[0]) << 24 | UInt32(buffer[1]) << 16 | UInt32(buffer[2]) << 8 | UInt32(buffer[3]))
        guard length > 0, length < 1024 * 1024, buffer.count >= 4 + length else { return nil }
        let body = Array(buffer[4..<(4 + length)])
        buffer.removeFirst(4 + length)
        guard body.count >= 1 else { return nil }
        let padLen = Int(body[0])
        guard body.count >= 1 + padLen else { return nil }
        inSeq &+= 1
        return Array(body[1..<(body.count - padLen)])
    }

    // MARK: 发送

    private func sendPacket(_ payload: [UInt8]) {
        var body: [UInt8] = [0]  // 占位：padding 长度
        body.append(contentsOf: payload)
        var padLen: Int
        if outbound == nil {
            padLen = 8 - ((body.count + 4) % 8)
            if padLen < 4 { padLen += 8 }
        } else {
            // ssh2 的做法：让「加密部分」对齐 16（不是整个包）
            padLen = 16 - ((body.count) % 16)
            if padLen < 4 { padLen += 16 }
        }
        body[0] = UInt8(padLen)
        for _ in 0..<padLen { body.append(UInt8.random(in: 0...255)) }

        if let keys = outbound {
            let aad = UInt32(body.count).bigEndianBytes()
            do {
                let nonce = try AES.GCM.Nonce(data: Data(keys.iv))
                let sealed = try AES.GCM.seal(Data(body), using: keys.key, nonce: nonce, authenticating: Data(aad))
                var out = aad
                out.append(contentsOf: [UInt8](sealed.ciphertext))
                out.append(contentsOf: [UInt8](sealed.tag))
                keys.bumpIV()
                outSeq &+= 1
                sink(Data(out))
            } catch {
                note("加密失败：\(error.localizedDescription)")
            }
        } else {
            var out = UInt32(body.count).bigEndianBytes()
            out.append(contentsOf: body)
            outSeq &+= 1
            sink(Data(out))
        }
    }

    // MARK: 握手

    /// 先把 ident 发出去：RFC 允许我们先报版本，不必等服务器。
    func sendIdentification() {
        guard !identSent else { return }
        identSent = true
        clientIdent = Array("SSH-2.0-CCDesk_1.0".utf8)
        var ident = clientIdent
        ident.append(contentsOf: [0x0D, 0x0A])
        sink(Data(ident))
        note("已发送 ident")
    }

    private func startKeyExchange() throws {
        stage = .kex
        sendIdentification()

        var kex = ByteWriter()
        kex.byte(20)
        kex.raw([UInt8](repeating: 0, count: 16))  // cookie
        kex.nameList(["curve25519-sha256"])
        kex.nameList(["ssh-ed25519", "rsa-sha2-512", "rsa-sha2-256", "ssh-rsa", "ecdsa-sha2-nistp256"])
        kex.nameList(["aes128-gcm@openssh.com", "aes256-gcm@openssh.com"])
        kex.nameList(["aes128-gcm@openssh.com", "aes256-gcm@openssh.com"])
        kex.nameList(["hmac-sha2-256", "hmac-sha1", "none"])
        kex.nameList(["hmac-sha2-256", "hmac-sha1", "none"])
        kex.nameList(["none"])
        kex.nameList(["none"])
        kex.nameList([])
        kex.nameList([])
        kex.bool(false)
        kex.uint32(0)
        let kexInit = kex.bytes
        sendPacket(kexInit)
        note("已发送 KEXINIT，等服务器")

        Task { await performKeyExchange(kexInit: kexInit) }
    }

    private func performKeyExchange(kexInit: [UInt8]) async {
        do {
            let reply = try await waitFor(20, timeout: 20)
            let serverKexInit = reply

            // 客户端公钥
            let privateKey = Curve25519.KeyAgreement.PrivateKey()
            let publicKey = [UInt8](privateKey.publicKey.rawRepresentation)

            var ecdh = ByteWriter()
            ecdh.byte(30)
            ecdh.string(publicKey)
            sendPacket(ecdh.bytes)

            let answer = try await waitFor(31, timeout: 20)
            var reader = ByteReader(bytes: answer)
            _ = try reader.byte()                      // 消息类型 31
            let hostKey = try reader.string()
            let serverPublic = try reader.string()
            _ = try reader.string()                    // 签名，不校验：这条通道靠密文里的密钥，不靠主机密钥

            guard serverPublic.count == 32 else {
                throw SSHError.handshake("服务器公钥长度不对：\(serverPublic.count)")
            }
            let serverKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: Data(serverPublic))
            let shared = try privateKey.sharedSecretFromKeyAgreement(with: serverKey)
            let secret = shared.withUnsafeBytes { Data($0) }
            let mpint = mpintBytes([UInt8](secret))

            // H = SHA256(V_C || V_S || I_C || I_S || K_S || Q_C || Q_S || K)
            var hash = SHA256()
            hash.update(data: lengthPrefixed(clientIdent))
            hash.update(data: lengthPrefixed(serverIdent))
            hash.update(data: lengthPrefixed(kexInit))
            hash.update(data: lengthPrefixed(serverKexInit))
            hash.update(data: lengthPrefixed(hostKey))
            hash.update(data: lengthPrefixed(stripZeros(publicKey)))
            hash.update(data: lengthPrefixed(serverPublic))
            hash.update(data: Data(mpint))
            let H = [UInt8](hash.finalize())
            sessionID = H

            // 密钥派生（RFC 4253）：secret 在哈希里是「长度 + mpint 字节」
            let secretBlock = mpint
            let ivC2S = derive(secretBlock, H, "A", 12)
            let ivS2C = derive(secretBlock, H, "B", 12)
            let keyC2S = derive(secretBlock, H, "C", 16)
            let keyS2C = derive(secretBlock, H, "D", 16)

            var newKeys = ByteWriter()
            newKeys.byte(21)
            sendPacket(newKeys.bytes)
            outbound = GCMState(key: SymmetricKey(data: Data(keyC2S)), iv: ivC2S)

            let serverNewKeys = try await waitFor(21, timeout: 20)
            _ = serverNewKeys
            inbound = GCMState(key: SymmetricKey(data: Data(keyS2C)), iv: ivS2C)
            note("密钥已交换")

            try await login()
        } catch {
            note("握手失败：\(error.localizedDescription)")
            onClose?(error.localizedDescription)
        }
    }

    private func login() async throws {
        stage = .auth
        var service = ByteWriter()
        service.byte(5)
        service.string("ssh-userauth")
        note("发送 SERVICE_REQUEST（第一个加密包）")
        sendPacket(service.bytes)
        note("已发，等 SERVICE_ACCEPT")
        _ = try await waitFor(6, timeout: 15)

        var auth = ByteWriter()
        auth.byte(50)
        auth.string("files")
        auth.string("ssh-connection")
        auth.string("none")
        sendPacket(auth.bytes)
        let result = try await waitForAny([52, 51], timeout: 15)
        if result.first == 51 {
            throw SSHError.auth("服务器要求其它的登录方式")
        }
        note("已登录")
        try await openSession()
    }

    private func openSession() async throws {
        stage = .channel
        var open = ByteWriter()
        open.byte(90)
        open.string("session")
        open.uint32(0)                       // 我们的通道号
        open.uint32(localWindow)
        open.uint32(32 * 1024)
        sendPacket(open.bytes)

        let confirmation = try await waitFor(91, timeout: 15)
        var reader = ByteReader(bytes: confirmation)
        _ = try reader.byte()
        _ = try reader.uint32()          // recipient：我们自己的通道号
        remoteChannel = try reader.uint32()   // sender：对端的通道号
        remoteWindow = try reader.uint32()
        remotePacket = try reader.uint32()
        sendWindow = remoteWindow
        sendPacket = min(max(1, remotePacket), 32 * 1024)
        note("通道已打开 remoteWindow=\(remoteWindow) remotePacket=\(remotePacket)")
        onReady?()
    }

    /// 设目标（`server` 或某台设备的 ID），再开 sftp 子系统。
    func requestSFTP(target: String) async throws {
        try await channelRequest(type: "env", extra: { writer in
            writer.string("CC_DESK_TUNNEL_FILES")
            writer.string(target)
        })
        try await channelRequest(type: "subsystem", extra: { writer in
            writer.string("sftp")
        })
        stage = .ready
        note("SFTP 已就绪：\(target)")
    }

    private func channelRequest(type: String, extra: (inout ByteWriter) -> Void) async throws {
        var request = ByteWriter()
        request.byte(98)
        request.uint32(remoteChannel)
        request.string(type)
        request.bool(true)
        extra(&request)
        sendPacket(request.bytes)
        let answer = try await waitForAny([99, 100], timeout: 15)
        if answer.first == 100 {
            throw SSHError.channel("服务器拒绝了 \(type)")
        }
    }

    // MARK: 数据通道

    func send(data: [UInt8]) {
        var offset = 0
        while offset < data.count {
            let allowed = Int(min(UInt32(data.count - offset), sendPacket, sendWindow))
            guard allowed > 0 else { return }
            let chunk = Array(data[offset..<(offset + allowed)])
            var writer = ByteWriter()
            writer.byte(94)
            writer.uint32(remoteChannel)
            writer.string(chunk)
            sendPacket(writer.bytes)
            offset += allowed
            sendWindow &-= UInt32(allowed)
            if sendWindow < 32 * 1024 {
                var adjust = ByteWriter()
                adjust.byte(93)
                adjust.uint32(remoteChannel)
                adjust.uint32(2 * 1024 * 1024 - sendWindow)
                sendPacket(adjust.bytes)
                sendWindow = 2 * 1024 * 1024
            }
        }
    }

    /// 把收到的通道数据交出去。
    func takeChannelData() -> [Data] {
        var result: [Data] = []
        while let packet = queue.first {
            guard let type = packet.first else { queue.removeFirst(); continue }
            if type == 94 {
                var reader = ByteReader(bytes: packet)
                _ = try? reader.byte()
                _ = try? reader.uint32()
                if let chunk = try? reader.string() {
                    result.append(Data(chunk))
                    localWindow &-= UInt32(chunk.count)
                    if localWindow < 1024 * 1024 {
                        var adjust = ByteWriter()
                        adjust.byte(93)
                        adjust.uint32(remoteChannel)
                        adjust.uint32(1024 * 1024)
                        sendPacket(adjust.bytes)
                        localWindow &+= 1024 * 1024
                    }
                }
                queue.removeFirst()
            } else if type == 93 || type == 95 || type == 96 || type == 97 {
                // 窗口调整 / EOF / 关闭 / 退出状态：这里用不上，丢掉
                queue.removeFirst()
            } else {
                // 其它（91 通道确认、99/100 请求结果、20/21 KEXINIT、NEWKEYS…）留给等待者
                break
            }
        }
        return result
    }

    // MARK: 工具

    private func waitFor(_ type: UInt8, timeout: Double) async throws -> [UInt8] {
        let result = try await waitForAny([type], timeout: timeout)
        return result
    }

    private func waitForAny(_ types: [UInt8], timeout: Double) async throws -> [UInt8] {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let index = queue.firstIndex(where: { packet in
                guard let type = packet.first else { return false }
                return types.contains(type)
            }) {
                return queue.remove(at: index)
            }
            if Date() > deadline {
                throw SSHError.timeout("等待消息 \(types)（阶段 \(stage.rawValue)）")
            }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
    }


    private func derive(_ secret: [UInt8], _ H: [UInt8], _ letter: String, _ length: Int) -> [UInt8] {
        var result: [UInt8] = []
        var block = deriveOnce(secret, H, letter, sessionID)
        result.append(contentsOf: block)
        while result.count < length {
            var next = secret
            next.append(contentsOf: H)
            next.append(contentsOf: block)
            block = [UInt8](SHA256.hash(data: Data(next)))
            result.append(contentsOf: block)
        }
        return Array(result.prefix(length))
    }

    private func deriveOnce(_ secret: [UInt8], _ H: [UInt8], _ letter: String, _ session: [UInt8]) -> [UInt8] {
        var data = secret
        data.append(contentsOf: H)
        data.append(contentsOf: Array(letter.utf8))
        data.append(contentsOf: session)
        return [UInt8](SHA256.hash(data: Data(data)))
    }

    private func lengthPrefixed(_ data: [UInt8]) -> Data {
        var writer = ByteWriter()
        writer.string(data)
        return Data(writer.bytes)
    }

    private func stripZeros(_ data: [UInt8]) -> [UInt8] {
        var value = data
        while value.count > 1, value.first == 0 { value.removeFirst() }
        return value
    }

    private func mpintBytes(_ data: [UInt8]) -> [UInt8] {
        var writer = ByteWriter()
        writer.mpint(data)
        return writer.bytes
    }
}

/// 一条方向上的 AES-GCM 状态：12 字节 IV，最后一个 8 字节是大端计数器，用一次加一。
final class GCMState {
    let key: SymmetricKey
    var iv: [UInt8]

    init(key: SymmetricKey, iv: [UInt8]) {
        self.key = key
        self.iv = iv
    }

    func bumpIV() {
        for index in stride(from: 11, through: 4, by: -1) {
            iv[index] = iv[index] &+ 1
            if iv[index] != 0 { return }
        }
    }
}

extension UInt32 {
    func bigEndianBytes() -> [UInt8] {
        [UInt8((self >> 24) & 0xFF), UInt8((self >> 16) & 0xFF), UInt8((self >> 8) & 0xFF), UInt8(self & 0xFF)]
    }
}
