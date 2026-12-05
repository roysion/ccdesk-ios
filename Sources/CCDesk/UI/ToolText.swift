import SwiftUI

enum ToolCategory {
    case command, edit, read, search, web, agent, other

    init(_ name: String) {
        switch name {
        case "Bash", "PowerShell": self = .command
        case "Edit", "MultiEdit", "Write", "NotebookEdit": self = .edit
        case "Read": self = .read
        case "Grep", "Glob": self = .search
        case "WebFetch", "WebSearch": self = .web
        case "Agent", "Task": self = .agent
        default: self = .other
        }
    }

    var icon: String {
        switch self {
        case .command: return "terminal"
        case .edit: return "square.and.pencil"
        case .read: return "doc.text"
        case .search: return "magnifyingglass"
        case .web: return "globe"
        case .agent: return "person.2"
        case .other: return "wrench.and.screwdriver"
        }
    }

    var key: String {
        switch self {
        case .command: return "command"
        case .edit: return "edit"
        case .read: return "read"
        case .search: return "search"
        case .web: return "web"
        case .agent: return "agent"
        case .other: return "other"
        }
    }
}

enum ToolText {
    static func fields(_ input: String) -> JSONValue {
        JSONValue.parse(input) ?? .null
    }

    static func subject(_ item: Item) -> String {
        let value = fields(item.toolInput)
        switch ToolCategory(item.toolName) {
        case .command:
            if let described = value.text("description"), !described.isEmpty { return described }
            let command = value.text("command") ?? item.toolInput
            return command.components(separatedBy: "\n").first ?? ""
        case .edit:
            return fileName(value.text("file_path") ?? value.text("notebook_path"))
        case .read:
            return fileName(value.text("file_path"))
        case .search:
            return value.text("pattern") ?? value.text("query") ?? ""
        case .web:
            return value.text("url") ?? value.text("query") ?? ""
        case .agent:
            return value.text("description") ?? ""
        case .other:
            return item.toolName
        }
    }

    static func fileName(_ path: String?) -> String {
        guard let path, !path.isEmpty else { return "" }
        return (path as NSString).lastPathComponent
    }

    static func verb(_ item: Item, running: Bool) -> String {
        if item.state == .approval { return Phrases.key("session:toolState.approval") }
        if item.state == .denied {
            return Phrases.key(item.expired ? "session:toolState.expired" : "session:toolState.denied")
        }
        if [ToolState.cancelled, ToolState.failed, ToolState.unknown].contains(item.state) {
            return Phrases.key("session:toolState.\(item.state.rawValue)")
        }
        let category = ToolCategory(item.toolName)
        return Phrases.key("session:tool.\(category.key).\(running ? "running" : "done")")
    }
}
