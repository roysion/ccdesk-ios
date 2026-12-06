import Foundation

/// 一条终端：服务端把 PTY 的原始字节以文本帧发来，这里只做最小清洗（去掉控制序列），
/// 够用来看 `ls`、`cat`、`base64` 的输出；不是完整的终端模拟器。
struct TerminalState {
    let sessionId: String
    var terminalId: String?
    var text: String = ""
    var alive = false
    var exitCode: Int?
    var requested = false
    let screen = TerminalScreen()

    mutating func append(_ chunk: String, limit: Int = 200_000) {
        text += TerminalText.clean(chunk)
        if text.count > limit { text = String(text.suffix(limit)) }
        screen.feed(chunk)
    }
}

enum TerminalText {
    /// 去掉 ANSI 控制序列和回车，保留可见文本。
    static func clean(_ input: String) -> String {
        var out = String()
        out.reserveCapacity(input.count)
        let iterator = Array(input.unicodeScalars)
        var index = 0
        while index < iterator.count {
            let scalar = iterator[index]
            if scalar == "\u{1B}" {
                // ESC
                if index + 1 < iterator.count {
                    let next = iterator[index + 1]
                    if next == "[" {
                        // CSI：到 0x40...0x7E 结束
                        var cursor = index + 2
                        while cursor < iterator.count {
                            let code = iterator[cursor].value
                            if code >= 0x40 && code <= 0x7E { cursor += 1; break }
                            cursor += 1
                        }
                        index = cursor
                        continue
                    }
                    if next == "]" {
                        // OSC：到 BEL 或 ESC \
                        var cursor = index + 2
                        while cursor < iterator.count {
                            if iterator[cursor] == "\u{7}" { cursor += 1; break }
                            if iterator[cursor] == "\u{1B}", cursor + 1 < iterator.count,
                               iterator[cursor + 1] == "\\" { cursor += 2; break }
                            cursor += 1
                        }
                        index = cursor
                        continue
                    }
                    index += 2
                    continue
                }
                index += 1
                continue
            }
            if scalar == "\r" { index += 1; continue }
            if scalar == "\u{7}" { index += 1; continue }
            if scalar == "\u{8}" {
                if !out.isEmpty { out.removeLast() }
                index += 1
                continue
            }
            out.unicodeScalars.append(scalar)
            index += 1
        }
        return out
    }
}
