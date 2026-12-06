import Foundation

/// 极简 ZIP 写入：只做 STORE（不压缩），任何解压工具都认。
/// 打包产物要的是「能把一堆文件带走」，不压缩反而更快、更不容易出错。
enum ZipWriter {
    struct Entry {
        let name: String
        let data: Data
        let modified: Date
    }

    static func write(_ entries: [Entry], to url: URL) throws {
        var archive = Data()
        var central = Data()

        for entry in entries {
            let name = Data(entry.name.utf8)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)
            let offset = UInt32(archive.count)
            let (time, date) = dosStamp(entry.modified)

            var local = Data()
            local.append(uint32: 0x0403_4B50)      // 本地文件头
            local.append(uint16: 20)               // 需要版本
            local.append(uint16: 0x0800)           // UTF-8 文件名
            local.append(uint16: 0)                // STORE
            local.append(uint16: time)
            local.append(uint16: date)
            local.append(uint32: crc)
            local.append(uint32: size)
            local.append(uint32: size)
            local.append(uint16: UInt16(name.count))
            local.append(uint16: 0)
            local.append(name)
            local.append(entry.data)
            archive.append(local)

            central.append(uint32: 0x0201_4B50)    // 中央目录
            central.append(uint16: 20)             // 生成版本
            central.append(uint16: 20)
            central.append(uint16: 0x0800)
            central.append(uint16: 0)
            central.append(uint16: time)
            central.append(uint16: date)
            central.append(uint32: crc)
            central.append(uint32: size)
            central.append(uint32: size)
            central.append(uint16: UInt16(name.count))
            central.append(uint16: 0)
            central.append(uint16: 0)
            central.append(uint16: 0)
            central.append(uint16: 0)
            central.append(uint32: 0)
            central.append(uint32: offset)
            central.append(name)
        }

        let centralOffset = UInt32(archive.count)
        archive.append(central)
        archive.append(uint32: 0x0605_4B50)        // 结束记录
        archive.append(uint16: 0)
        archive.append(uint16: 0)
        archive.append(uint16: UInt16(entries.count))
        archive.append(uint16: UInt16(entries.count))
        archive.append(uint32: UInt32(central.count))
        archive.append(uint32: centralOffset)
        archive.append(uint16: 0)

        try archive.write(to: url)
    }

    private static func dosStamp(_ date: Date) -> (UInt16, UInt16) {
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, parts.year ?? 2026)
        let month = parts.month ?? 1
        let day = parts.day ?? 1
        let hour = parts.hour ?? 0
        let minute = parts.minute ?? 0
        let second = (parts.second ?? 0) / 2
        let time = UInt16((hour << 11) | (minute << 5) | second)
        let stamp = UInt16(((year - 1980) << 9) | (month << 5) | day)
        return (time, stamp)
    }

    private static let crcTable: [UInt32] = {
        (0..<256).map { index -> UInt32 in
            var value = UInt32(index)
            for _ in 0..<8 {
                value = (value & 1) == 1 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
            }
            return value
        }
    }()

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            for byte in buffer {
                crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFF_FFFF
    }
}

private extension Data {
    mutating func append(uint16 value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }

    mutating func append(uint32 value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
}
