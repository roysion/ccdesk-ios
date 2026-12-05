import Foundation

/// 把服务端下发的 phrase 渲染成中文。词条来自仓库的 zh-CN 目录（`tools/make-phrases.mjs` 生成）。
enum Phrases {
    private static let catalog: [String: String] = {
        guard let url = Bundle.main.url(forResource: "phrases", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let table = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return table
    }()

    /// 客户端自己用的词条：`Phrases.key("session:approval.allow")`。
    static func key(_ key: String, _ params: [String: String] = [:]) -> String {
        var template = lookup(key)
        for (name, value) in params {
            template = template.replacingOccurrences(of: "{{\(name)}}", with: value)
        }
        return template
    }

    static func has(_ key: String) -> Bool {
        catalog[key] != nil || catalog["\(key)_other"] != nil
    }

    static func render(_ phrase: Phrase) -> String {
        var result = lookup(phrase.key)
        for (name, value) in phrase.params {
            result = result.replacingOccurrences(of: "{{\(name)}}", with: string(value))
        }
        return result
    }

    private static func lookup(_ key: String) -> String {
        catalog[key] ?? catalog["\(key)_other"] ?? key
    }

    /// 一个可能是 phrase 的值：字符串原样、数字按数字、phrase 渲染、数组用顿号连接。
    private static func string(_ value: JSONValue) -> String {
        switch value {
        case .string(let text): return text
        case .number(let number):
            return number == number.rounded() ? String(Int(number)) : String(format: "%g", number)
        case .array(let items): return items.map(string).joined(separator: "、")
        case .object: return JSONValue.renderPhrase(value) ?? ""
        case .bool(let flag): return flag ? "true" : "false"
        case .null: return ""
        }
    }
}
