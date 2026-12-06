import Foundation

/// 一个够用的终端屏幕：记住光标位置、擦除行、上下移动。
/// Claude Code 的界面是 TUI，只剥控制符会变成一团乱码，所以这里做一张真实的字符网格。
final class TerminalScreen {
    private(set) var cols: Int
    private(set) var rows: Int
    private var grid: [[Character]]
    private var row = 0
    private var col = 0
    private var pending: String = ""      // 半个转义序列
    private var utf8Buffer: [UInt8] = []

    init(cols: Int = 100, rows: Int = 40) {
        self.cols = cols
        self.rows = rows
        grid = Array(repeating: Array(repeating: " ", count: cols), count: rows)
    }

    func resize(cols newCols: Int, rows newRows: Int) {
        guard newCols > 10, newRows > 4 else { return }
        var next = Array(repeating: Array(repeating: Character(" "), count: newCols), count: newRows)
        for r in 0..<min(rows, newRows) {
            for c in 0..<min(cols, newCols) { next[r][c] = grid[r][c] }
        }
        grid = next
        cols = newCols
        rows = newRows
        row = min(row, rows - 1)
        col = min(col, cols - 1)
    }

    func clear() {
        grid = Array(repeating: Array(repeating: " ", count: cols), count: rows)
        row = 0
        col = 0
    }

    /// 显示用的文本：去掉尾部空行。
    var text: String {
        var lines: [String] = []
        for line in grid { lines.append(String(line).replacingOccurrences(of: "\u{0}", with: "")) }
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        return lines.map { $0.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) }
            .joined(separator: "\n")
    }

    func feed(_ chunk: String) {
        for scalar in chunk.unicodeScalars {
            consume(scalar)
        }
    }

    private func consume(_ scalar: Unicode.Scalar) {
        if !pending.isEmpty {
            pending.unicodeScalars.append(scalar)
            if finishEscapeIfComplete() { return }
            return
        }
        switch scalar {
        case "\u{1B}":
            pending = "\u{1B}"
        case "\r":
            col = 0
        case "\n":
            lineFeed()
        case "\u{8}":
            if col > 0 { col -= 1 }
        case "\t":
            let next = ((col / 8) + 1) * 8
            col = min(cols - 1, next)
        case "\u{7}":
            break
        default:
            if scalar.value < 0x20 { return }
            put(Character(scalar))
        }
    }

    private func put(_ character: Character) {
        if col >= cols { col = 0; lineFeed() }
        guard row >= 0, row < rows, col >= 0, col < cols else { return }
        grid[row][col] = character
        col += 1
    }

    private func lineFeed() {
        if row == rows - 1 {
            grid.removeFirst()
            grid.append(Array(repeating: " ", count: cols))
        } else {
            row += 1
        }
    }

    /// 返回 true 表示这个转义序列已经处理完。
    private func finishEscapeIfComplete() -> Bool {
        let scalars = Array(pending.unicodeScalars)
        guard scalars.count >= 2 else { return false }
        let second = scalars[1]
        if second == "[" {
            // CSI：等到终止字节（0x40...0x7E）
            for scalar in scalars.dropFirst(2) {
                if scalar.value >= 0x40 && scalar.value <= 0x7E {
                    applyCSI(String(String.UnicodeScalarView(scalars)))
                    pending = ""
                    return true
                }
            }
            return false
        }
        if second == "]" {
            // OSC：到 BEL 或 ESC \
            if scalars.last == "\u{7}" || (scalars.count >= 2 && scalars[scalars.count - 1] == "\\") {
                pending = ""
                return true
            }
            return false
        }
        pending = ""
        return true
    }

    private func applyCSI(_ sequence: String) {
        guard let final = sequence.last else { return }
        let body = sequence.dropFirst(2).dropLast()
        let numbers = body.split(separator: ";").compactMap { Int($0) }
        let first = numbers.first ?? 0
        switch final {
        case "A": row = max(0, row - max(1, first))
        case "B": row = min(rows - 1, row + max(1, first))
        case "C": col = min(cols - 1, col + max(1, first))
        case "D": col = max(0, col - max(1, first))
        case "H", "f":
            row = min(rows - 1, max(0, (numbers.first ?? 1) - 1))
            col = min(cols - 1, max(0, (numbers.count > 1 ? numbers[1] : 1) - 1))
        case "J":
            if first == 2 || first == 3 { clear() }
        case "K":
            if row >= 0, row < rows {
                for c in max(0, col)..<cols { grid[row][c] = " " }
            }
        default:
            break
        }
    }
}
