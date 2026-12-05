import SwiftUI

struct SessionListView: View {
    @EnvironmentObject private var app: AppModel
    var onOpen: (String) -> Void
    var onNewSession: () -> Void
    var onSettings: () -> Void

    @State private var search = ""

    private enum Row: Identifiable {
        case device(String)
        case project(String)
        case session(SessionInfo)

        var id: String {
            switch self {
            case .device(let name): return "d:\(name)"
            case .project(let name): return "p:\(name)"
            case .session(let session): return session.id
            }
        }
    }

    var body: some View {
        List {
            if let quota = quotaLine {
                Section {
                    HStack {
                        Text(Phrases.key("account:quota.used"))
                        Spacer()
                        Text(quota).foregroundStyle(.secondary)
                    }
                    .font(.footnote)
                }
            }
            ForEach(rows) { row in
                switch row {
                case .device(let name):
                    Text(name)
                        .font(.headline)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .padding(.top, 8)
                case .project(let name):
                    Text(name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                case .session(let session):
                    Button {
                        onOpen(session.id)
                    } label: {
                        SessionRow(session: session)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            app.delete(session)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $search, prompt: "搜索会话")
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView(
                    app.sessions.isEmpty ? "还没有会话" : "没有匹配的会话",
                    systemImage: "bubble.left.and.bubble.right"
                )
            }
        }
        .navigationTitle("会话")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: onSettings) {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("设置")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: onNewSession) {
                    Image(systemName: "square.and.pencil")
                }
                .accessibilityLabel("新建会话")
            }
        }
        .refreshable {
            if let id = app.selectedSessionId { app.open(sessionId: id) }
        }
    }

    private var quotaLine: String? {
        let rows = app.quota.headline
        guard !rows.isEmpty else { return nil }
        return rows.map { "\($0.label) \($0.percent)%" }.joined(separator: " · ")
    }

    private var rows: [Row] {
        let keyword = search.trimmingCharacters(in: .whitespaces)
        var result: [Row] = []
        for group in app.groupedSessions {
            let projects = group.projects.filter { project in
                keyword.isEmpty || project.sessions.contains { session in
                    session.title.localizedCaseInsensitiveContains(keyword)
                        || session.projectPath.localizedCaseInsensitiveContains(keyword)
                } || project.name.localizedCaseInsensitiveContains(keyword)
            }
            guard !projects.isEmpty else { continue }
            result.append(.device(group.device.isEmpty ? Phrases.key("nav:elsewhere") : group.device))
            for project in projects {
                if projects.count > 1 { result.append(.project(project.name)) }
                for session in project.sessions {
                    if keyword.isEmpty || matches(session, keyword) || project.name.localizedCaseInsensitiveContains(keyword) {
                        result.append(.session(session))
                    }
                }
            }
        }
        return result
    }

    private func matches(_ session: SessionInfo, _ keyword: String) -> Bool {
        session.title.localizedCaseInsensitiveContains(keyword)
            || session.projectPath.localizedCaseInsensitiveContains(keyword)
    }
}

struct SessionRow: View {
    @EnvironmentObject private var app: AppModel
    let session: SessionInfo

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(session.title)
                        .font(.body)
                        .lineLimit(2)
                        .foregroundStyle(.primary)
                    if session.muted {
                        Image(systemName: "bell.slash")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(isWaiting ? Theme.warn : .secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if isRunning {
                Circle()
                    .fill(isWaiting ? Theme.warn : Theme.accent)
                    .frame(width: 8, height: 8)
                    .padding(.top, 6)
            }
        }
        .contentShape(Rectangle())
        .padding(.vertical, 2)
    }

    private var run: RunRef? { session.activeRun }

    private var isRunning: Bool { run.map { $0.isAtWork } ?? false }

    private var isWaiting: Bool { run?.status == "awaiting_approval" }

    private var subtitle: String {
        let project = app.projectName(session)
        var parts: [String] = [project]
        if let run {
            if run.surface == "terminal" {
                parts.append(Phrases.key("session:terminal.working"))
            } else if run.waiting == "background" {
                parts.append(Phrases.key("nav:activity.background"))
            } else if run.status == "awaiting_approval" {
                parts.append(run.waiting == "question"
                             ? Phrases.key("nav:activity.question")
                             : Phrases.key("nav:activity.approval"))
            } else {
                parts.append(Phrases.key("nav:activity.running"))
            }
        } else {
            parts.append(Time.ago(session.updatedAt))
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct NewSessionView: View {
    @EnvironmentObject private var app: AppModel
    var onCreated: (String?) -> Void

    @State private var title = ""
    @State private var target = ""

    var body: some View {
        Form {
            Section("名称") {
                TextField("新会话", text: $title)
            }
            Section("在哪运行") {
                Picker("目标", selection: $target) {
                    Text("服务端（在服务器容器里执行）").tag("")
                    ForEach(app.projects) { project in
                        Text("\(project.device.name) · \(project.displayName)").tag(project.id)
                    }
                }
                Text("手机没有自己的项目目录，所以只能选服务端，或在某台在线电脑已有的项目里新建。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section {
                Button("新建") {
                    let project = app.projects.first { $0.id == target }
                    app.createSession(title: title, project: project)
                    onCreated(nil)
                }
                .disabled(!app.phase.isReady)
            }
        }
        .navigationTitle("新建会话")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { onCreated(nil) }
            }
        }
    }
}
