import Foundation

/// 一条线上消息的通用 JSON 形状。
///
/// 用它而不是强类型 `Codable` 模型，是因为协议里同一个字段在不同事件上可能是字符串、数字或
/// `{key, params}` 形式的 phrase；强类型解码遇到没预期的形状会把整帧丢掉，而这一帧里可能是一次审批请求。
/// 这里逐字段取用，任何一项取不到都只影响那一项。
enum JSONValue {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    static func parse(_ data: Data) -> JSONValue? {
        guard let any = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        return JSONValue(any)
    }

    static func parse(_ text: String) -> JSONValue? {
        parse(Data(text.utf8))
    }

    init(_ any: Any) {
        switch any {
        case let value as NSNull:
            _ = value
            self = .null
        case let value as NSNumber:
            // JSONSerialization 把 true/false 也解析成 NSNumber，用类型判断分开
            if CFGetTypeID(value) == CFBooleanGetTypeID() {
                self = .bool(value.boolValue)
            } else {
                self = .number(value.doubleValue)
            }
        case let value as String:
            self = .string(value)
        case let value as [Any]:
            self = .array(value.map { JSONValue($0) })
        case let value as [String: Any]:
            self = .object(value.mapValues { JSONValue($0) })
        default:
            self = .null
        }
    }

    // MARK: 取值

    subscript(key: String) -> JSONValue? {
        if case .object(let fields) = self { return fields[key] }
        return nil
    }

    var isMissing: Bool {
        switch self {
        case .null: return true
        default: return false
        }
    }

    var string: String? {
        if case .string(let text) = self { return text }
        return nil
    }

    var number: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    var integer: Int? {
        if case .number(let value) = self { return Int(value) }
        return nil
    }

    var boolean: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var array: [JSONValue]? {
        if case .array(let items) = self { return items }
        return nil
    }

    var object: [String: JSONValue]? {
        if case .object(let fields) = self { return fields }
        return nil
    }

    /// 字符串字段；phrase 会被渲染成中文；数字按整数/小数写出。
    func text(_ key: String) -> String? {
        guard let value = self[key] else { return nil }
        return value.asText
    }

    /// 值本身当作一段文字：字符串、渲染后的 phrase，或数字。
    var asText: String? {
        switch self {
        case .string(let text): return text
        case .number(let value):
            return value == value.rounded() ? String(Int(value)) : String(format: "%g", value)
        case .object:
            return JSONValue.renderPhrase(self)
        case .bool(let value): return value ? "true" : "false"
        default: return nil
        }
    }

    /// 服务端的 `{key, params}` 文本。
    static func renderPhrase(_ value: JSONValue) -> String? {
        guard let key = value.text("key") else { return nil }
        let phrase = Phrase(key: key, params: value["params"]?.object ?? [:])
        return Phrases.render(phrase)
    }

    func int(_ key: String) -> Int? { self[key]?.integer }
    func double(_ key: String) -> Double? { self[key]?.number }
    func bool(_ key: String) -> Bool? { self[key]?.boolean }
    func list(_ key: String) -> [JSONValue]? { self[key]?.array }
    func fields(_ key: String) -> [String: JSONValue]? { self[key]?.object }
}

/// phrase 的渲染入参：键 → 原始 JSON 值。
struct Phrase {
    let key: String
    let params: [String: JSONValue]
}
