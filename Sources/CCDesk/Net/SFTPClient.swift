import Foundation

/// 一个 SFTP 条目。
struct SFTPEntry: Identifiable, Hashable {
    let name: String
    let path: String
    let isDirectory: Bool
    let size: UInt64
    let modified: Date?

    var id: String { path }
}

enum SFTPError: LocalizedError {
    case status(UInt32, String)
    case protocolError(String)
    case timeout(String)

    var errorDescription: String? {
        switch self {
        case .status(let code, let text):
            return text.isEmpty ? "SFTP 状态 \(code)" : text
        case .protocolError(let text): return "SFTP 协议错误：\(text)"
        case .timeout(let text): return "SFTP 超时：\(text)"
        }
    }
}

/// SFTP v3 客户端：只做看得见的几件事 —— 列目录、读文件、看属性。
@MainActor
final class SFTPClient {
    private let send: ([UInt8]) -> Void
    private var buffer: [UInt8] = []
    private var nextId: UInt32 = 1
    private var pending: [UInt32: CheckedContinuation<(UInt8, ByteReader), Error>] = [:]
    private var waitingVersion: CheckedContinuation<UInt32, Error>?
    private(set) var ready = false

    init(send: @escaping ([UInt8]) -> Void) {
        self.send = send
    }

    func receive(_ data: Data) {
        buffer.append(contentsOf: [UInt8](data))
        while true {
            guard buffer.count >= 4 else { return }
            let length = Int(UInt32(buffer[0]) << 24 | UInt32(buffer[1]) << 16 | UInt32(buffer[2]) << 8 | UInt32(buffer[3]))
            guard length > 0, length <= 1024 * 1024 else { return }
            guard buffer.count >= 4 + length else { return }
            let body = Array(buffer[4..<(4 + length)])
            buffer.removeFirst(4 + length)
            guard let type = body.first else { continue }
            var reader = ByteReader(bytes: body)
            _ = try? reader.byte()
            if type == 2 {
                // VERSION：type + uint32 version，没有请求号
                let version = (try? reader.uint32()) ?? 0
                Diagnostics.shared.note("SFTP：VERSION \(version)")
                waitingVersion?.resume(returning: version)
                waitingVersion = nil
                continue
            }
            guard let id = try? reader.uint32() else { continue }
            if let waiter = pending.removeValue(forKey: id) {
                waiter.resume(returning: (type, reader))
            }
        }
    }

    // MARK: 请求

    private func request(_ type: UInt8, _ body: (inout ByteWriter) -> Void) async throws -> (UInt8, ByteReader) {
        let id = nextId
        nextId &+= 1
        var writer = ByteWriter()
        writer.uint32(0)  // 长度占位
        writer.byte(type)
        writer.uint32(id)
        body(&writer)
        var bytes = writer.bytes
        let length = UInt32(bytes.count - 4)
        bytes[0] = UInt8((length >> 24) & 0xFF)
        bytes[1] = UInt8((length >> 16) & 0xFF)
        bytes[2] = UInt8((length >> 8) & 0xFF)
        bytes[3] = UInt8(length & 0xFF)
        send(bytes)

        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                if let waiter = self.pending.removeValue(forKey: id) {
                    waiter.resume(throwing: SFTPError.timeout("请求 \(type) 没有回应"))
                }
            }
        }
    }

    func start() async throws {
        var writer = ByteWriter()
        writer.uint32(0)
        writer.byte(1)
        writer.uint32(3)          // 版本 3
        var bytes = writer.bytes
        let length = UInt32(bytes.count - 4)
        bytes[0] = UInt8((length >> 24) & 0xFF)
        bytes[1] = UInt8((length >> 16) & 0xFF)
        bytes[2] = UInt8((length >> 8) & 0xFF)
        bytes[3] = UInt8(length & 0xFF)
        send(bytes)
        Diagnostics.shared.note("SFTP：已发 INIT")

        let version = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt32, Error>) in
            waitingVersion = continuation
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                if let waiter = self.waitingVersion {
                    self.waitingVersion = nil
                    waiter.resume(throwing: SFTPError.timeout("等 VERSION 超时"))
                }
            }
        }
        guard version >= 3 else { throw SFTPError.protocolError("服务器版本 \(version) 太低") }
        ready = true
    }

    /// 把相对/绝对路径解析成规范路径。
    func realpath(_ path: String) async throws -> String {
        let (type, reader) = try await request(16) { writer in
            writer.string(path)
        }
        guard type == 104 else { throw statusError(type, reader) }
        var copy = reader
        let count = try copy.uint32()
        guard count >= 1 else { throw SFTPError.protocolError("REALPATH 没有名字") }
        return try copy.text()
    }

    func list(_ path: String) async throws -> [SFTPEntry] {
        let (openType, openReader) = try await request(11) { writer in   // OPENDIR
            writer.string(path)
        }
        guard openType == 102 else { throw statusError(openType, openReader) }
        var openCopy = openReader
        let handle = try openCopy.string()

        var entries: [SFTPEntry] = []
        var finished = false
        while !finished {
            let (type, reader) = try await request(12) { writer in        // READDIR
                writer.string(handle)
            }
            switch type {
            case 104:
                var copy = reader
                let count = try copy.uint32()
                for _ in 0..<count {
                    let name = try copy.text()
                    _ = try copy.string()                                  // longname
                    let attributes = try Self.readAttributes(&copy)
                    if name == "." || name == ".." { continue }
                    entries.append(SFTPEntry(
                        name: name,
                        path: Self.join(path, name),
                        isDirectory: attributes.isDirectory,
                        size: attributes.size,
                        modified: attributes.modified
                    ))
                }
            case 101:
                finished = true
            default:
                throw statusError(type, reader)
            }
        }
        _ = try? await request(4) { writer in writer.string(handle) }       // CLOSE
        return entries.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    func read(_ path: String, maxBytes: Int = 32 * 1024 * 1024) async throws -> Data {
        let (openType, openReader) = try await request(3) { writer in       // OPEN
            writer.string(path)
            writer.uint32(0x0000_0001)                                     // SSH_FXF_READ
            writer.uint32(0)                                               // 无属性
        }
        guard openType == 102 else { throw statusError(openType, openReader) }
        var openCopy = openReader
        let handle = try openCopy.string()

        var data = Data()
        var offset: UInt64 = 0
        let chunk = 32 * 1024
        while data.count < maxBytes {
            let (type, reader) = try await request(5) { writer in           // READ
                writer.string(handle)
                writer.uint64(offset)
                writer.uint32(UInt32(chunk))
            }
            if type == 101 {
                var copy = reader
                let code = try copy.uint32()
                if code == 1 { break }                                      // EOF
                throw SFTPError.status(code, "读取失败（状态 \(code)）")
            }
            guard type == 103 else { throw statusError(type, reader) }
            var copy = reader
            let bytes = try copy.string()
            if bytes.isEmpty { break }
            data.append(contentsOf: bytes)
            offset += UInt64(bytes.count)
            if bytes.count < chunk { break }
        }
        _ = try? await request(4) { writer in writer.string(handle) }        // CLOSE
        return data
    }

    /// 上传：WRITE | CREAT | TRUNC。
    func write(_ path: String, data: Data) async throws {
        let (openType, openReader) = try await request(3) { writer in
            writer.string(path)
            writer.uint32(0x0000_0002 | 0x0000_0008 | 0x0000_0010)
            writer.uint32(0)
        }
        guard openType == 102 else { throw statusError(openType, openReader) }
        var copy = openReader
        let handle = try copy.string()

        var offset = 0
        let chunkSize = 32 * 1024
        let bytes = [UInt8](data)
        while offset < bytes.count {
            let end = min(offset + chunkSize, bytes.count)
            let chunk = Array(bytes[offset..<end])
            let (type, reader) = try await request(6) { writer in
                writer.string(handle)
                writer.uint64(UInt64(offset))
                writer.string(chunk)
            }
            if type != 101 { throw statusError(type, reader) }
            offset = end
        }
        _ = try? await request(4) { writer in writer.string(handle) }
    }

    /// 建目录；已存在算成功。
    func mkdir(_ path: String) async throws {
        let (type, reader) = try await request(14) { writer in writer.string(path) }
        if type == 101 {
            var copy = reader
            let code = (try? copy.uint32()) ?? 0
            if code != 0 && code != 4 { throw SFTPError.status(code, "建目录失败") }
        } else {
            throw statusError(type, reader)
        }
    }

    func remove(_ path: String) async throws {
        let (type, reader) = try await request(13) { writer in writer.string(path) }  // REMOVE
        guard type == 101 else { throw statusError(type, reader) }
        var copy = reader
        let code = try copy.uint32()
        if code != 0 { throw SFTPError.status(code, "删除失败") }
    }

    // MARK: 解析

    private struct Attributes {
        var isDirectory = false
        var size: UInt64 = 0
        var modified: Date?
    }

    private static func readAttributes(_ reader: inout ByteReader) throws -> Attributes {
        var result = Attributes()
        let flags = try reader.uint32()
        if flags & 0x0000_0001 != 0 { result.size = try reader.uint64() }
        if flags & 0x0000_0002 != 0 { _ = try reader.uint32(); _ = try reader.uint32() }
        if flags & 0x0000_0004 != 0 {
            let permissions = try reader.uint32()
            result.isDirectory = (permissions & 0o170000) == 0o040000
        }
        if flags & 0x0000_0008 != 0 {
            _ = try reader.uint32()
            let seconds = try reader.uint32()
            result.modified = Date(timeIntervalSince1970: TimeInterval(seconds))
        }
        if flags & 0x8000_0000 != 0 {
            let count = try reader.uint32()
            for _ in 0..<count { _ = try reader.string(); _ = try reader.string() }
        }
        return result
    }

    private func statusError(_ type: UInt8, _ reader: ByteReader) -> Error {
        var copy = reader
        let code = (try? copy.uint32()) ?? 0
        let message = (try? copy.text()) ?? ""
        _ = type
        return SFTPError.status(code, message.isEmpty ? "服务器返回状态 \(code)" : message)
    }

    static func join(_ base: String, _ name: String) -> String {
        if base == "/" || base.isEmpty { return "/" + name }
        return base.hasSuffix("/") ? base + name : base + "/" + name
    }

    static func parent(_ path: String) -> String {
        guard path != "/", !path.isEmpty else { return "/" }
        var parts = path.split(separator: "/").map(String.init)
        if parts.count <= 1 { return "/" }
        parts.removeLast()
        return "/" + parts.joined(separator: "/")
    }
}
