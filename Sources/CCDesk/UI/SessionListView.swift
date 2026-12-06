import SwiftUI

struct SessionListView: View {
    @EnvironmentObject private var app: AppModel
    var onOpen: (String) -> Void
    var onNewSession: () -> Void
    var onSettings: () -> Void

    @State private var search = ""
    @State private var renaming: SessionInfo?
    @State private var renameText = ""
    @State private var deleting: SessionInfo?
    @State private var moving: SessionInfo?
    @State private var showFiles = false
    @State private var showPalette = false
    @State private var showInbox = false
    @State private var showUsage = false
    @State private var showTerminal = false

    var body: some View {
        List {
            if !app.attention.isEmpty {
                Section {
                    ForEach(attentionSessions) { session in
                        Button { onOpen(session.id) } label: {
                            SessionRow(session: session, attention: true)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    HStack(spacing: 6) {
                        Image(systemName: "bell.badge.fill")
                        Text("等你处理")
                        Spacer()
                        Text("\(app.attention.count)")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.warn)
                }
            }

            ForEach(rows) { row in
                switch row {
                case .device(let name, let ready):
                    HStack(spacing: 7) {
                        StatusDot(tone: ready ? .ok : .off)
                        Text(name).font(.headline)
                        Spacer()
                        Text(ready ? Phrases.key("nav:online") : Phrases.key("nav:offline"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .padding(.top, 10)
                case .project(let name):
                    Text(name)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                case .session(let session):
                    sessionRow(session)
                }
            }

            if app.sessions.isEmpty && app.phase.isReady {
                EmptyHint(
                    title: Phrases.key("nav:noSessions"),
                    detail: "在服务端或某台在线电脑的项目里新建一个",
                    systemImage: "bubble.left.and.bubble.right"
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $search, prompt: Text("搜索会话或项目"))
        .refreshable {
            if let id = app.selectedSessionId {
                app.open(sessionId: id)
            } else if let first = app.sessions.first {
                app.open(sessionId: first.id)
            }
        }
        .navigationTitle("会话")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                HStack(spacing: 14) {
                    Button(action: onSettings) {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("设置")
                    Button {
                        showInbox = true
                    } label: {
                        Image(systemName: app.attention.isEmpty ? "tray" : "tray.full.fill")
                            .foregroundStyle(app.attention.isEmpty ? Color.accentColor : Theme.warn)
                    }
                    .accessibilityLabel("等你处理")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showPalette = true
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .accessibilityLabel("命令")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    app.openFiles(target: "server")
                    showFiles = true
                } label: {
                    Image(systemName: "folder")
                }
                .accessibilityLabel("文件")
                .disabled(!app.filesAvailable)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: onNewSession) {
                    Image(systemName: "square.and.pencil")
                }
                .accessibilityLabel("新建会话")
            }
        }
        .alert(Phrases.key("session:rename.title"), isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField(Phrases.key("session:rename.name"), text: $renameText)
            Button(Phrases.key("common:cancel"), role: .cancel) { renaming = nil }
            Button(Phrases.key("common:save")) {
                if let session = renaming { app.rename(session, to: renameText) }
                renaming = nil
            }
        }
        .confirmationDialog(
            Phrases.key("session:delete.question", ["title": deleting?.title ?? ""]),
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible
        ) {
            Button(Phrases.key("session:delete.confirm"), role: .destructive) {
                if let session = deleting { app.delete(session) }
                deleting = nil
            }
            Button(Phrases.key("common:cancel"), role: .cancel) { deleting = nil }
        }
        .sheet(isPresented: $showFiles) {
            NavigationStack { FilesView(session: app.files) }
        }
        .sheet(isPresented: $showPalette) {
            CommandPalette(
                onOpenSession: { id in onOpen(id) },
                onOpenFiles: { app.openFiles(target: "server"); showFiles = true },
                onOpenTerminal: { app.openTerminal(); showTerminal = true },
                onOpenUsage: { showUsage = true },
                onNewSession: { onNewSession() }
            )
        }
        .sheet(isPresented: $showInbox) {
            ApprovalInbox { id in onOpen(id) }
        }
        .sheet(isPresented: $showUsage) {
            UsageView()
        }
        .sheet(isPresented: $showTerminal) {
            TerminalView()
        }
        .sheet(item: $moving) { session in
            NavigationStack {
                MoveSessionView(session: session) { moving = nil }
            }
        }
    }

    @ViewBuilder
    private func sessionRow(_ session: SessionInfo) -> some View {
        Button { onOpen(session.id) } label: {
            SessionRow(session: session, attention: app.attention.contains(session.id))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                renameText = session.title
                renaming = session
            } label: {
                Label(Phrases.key("session:action.rename"), systemImage: "pencil")
            }
            Button {
                app.mute(session, muted: !session.muted)
            } label: {
                Label(Phrases.key(session.muted ? "nav:unmute" : "nav:mute"),
                      systemImage: session.muted ? "bell" : "bell.slash")
            }
            if app.desktopCommandsAvailable {
                Button {
                    moving = session
                } label: {
                    Label(Phrases.key("session:action.move"), systemImage: "folder")
                }
                Button {
                    app.fork(session)
                } label: {
                    Label(Phrases.key("session:action.fork"), systemImage: "arrow.triangle.branch")
                }
            }
            Divider()
            Button(role: .destructive) {
                deleting = session
            } label: {
                Label(Phrases.key("session:action.delete"), systemImage: "trash")
            }
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                deleting = session
            } label: {
                Label(Phrases.key("session:action.delete"), systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading) {
            Button {
                app.mute(session, muted: !session.muted)
            } label: {
                Label(Phrases.key(session.muted ? "nav:unmute" : "nav:mute"),
                      systemImage: session.muted ? "bell" : "bell.slash")
            }
            .tint(.orange)
        }
    }

    private var attentionSessions: [SessionInfo] {
        app.sessions.filter { app.attention.contains($0.id) }
    }

    private enum Row: Identifiable {
        case device(String, Bool)
        case project(String)
        case session(SessionInfo)

        var id: String {
            switch self {
            case .device(let name, _): return "d:\(name)"
            case .project(let name): return "p:\(name)"
            case .session(let session): return session.id
            }
        }
    }

    private var rows: [Row] {
        let keyword = search.trimmingCharacters(in: .whitespaces)
        var result: [Row] = []
        for group in app.groupedSessions {
            let matched = group.projects.compactMap { project -> (String, [SessionInfo])? in
                let sessions = project.sessions.filter { session in
                    keyword.isEmpty
                        || session.title.localizedCaseInsensitiveContains(keyword)
                        || session.projectPath.localizedCaseInsensitiveContains(keyword)
                        || project.name.localizedCaseInsensitiveContains(keyword)
                }
                return sessions.isEmpty ? nil : (project.name, sessions)
            }
            guard !matched.isEmpty else { continue }
            result.append(.device(group.device, group.ready))
            for (name, sessions) in matched {
                if group.projects.count > 1 { result.append(.project(name)) }
                result.append(contentsOf: sessions.map { Row.session($0) })
            }
        }
        return result
    }
}

struct SessionRow: View {
    @EnvironmentObject private var app: AppModel
    let session: SessionInfo
    var attention = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(session.title)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                    .foregroundStyle(.primary)
                if session.muted {
                    Image(systemName: "bell.slash.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
                if let chip { chip }
            }
            HStack(spacing: 5) {
                Text(app.projectName(session)).lineLimit(1)
                Text("·")
                Text(meta).lineLimit(1)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .rowTapArea()
        .padding(.vertical, 3)
    }

    private var chip: AnyView? {
        if attention {
            return AnyView(Chip(text: Phrases.key("nav:activity.approval"),
                                systemImage: "bell.badge.fill", tint: Theme.warn))
        }
        guard let run = session.activeRun else { return nil }
        if run.surface == "terminal" {
            return AnyView(Chip(text: Phrases.key("session:terminal.working"),
                                systemImage: "terminal", tint: Theme.accent))
        }
        if run.waiting == "background" {
            return AnyView(Chip(text: Phrases.key("nav:activity.background"),
                                systemImage: "clock", tint: .secondary))
        }
        if run.status == "awaiting_approval" {
            let text = run.waiting == "question"
                ? Phrases.key("nav:activity.question")
                : Phrases.key("nav:activity.approval")
            return AnyView(Chip(text: text, systemImage: "hand.raised.fill", tint: Theme.warn))
        }
        return AnyView(Chip(text: Phrases.key("nav:activity.running"),
                            systemImage: "waveform", tint: Theme.accent))
    }

    private var meta: String {
        if let run = session.activeRun, run.waiting != "background" {
            return app.deviceName(session.device?.id)
        }
        return "\(app.deviceName(session.device?.id)) · \(Time.ago(session.updatedAt))"
    }
}

/// 把会话移到一个项目里（可以选别的在线电脑上的项目）。
struct MoveSessionView: View {
    @EnvironmentObject private var app: AppModel
    let session: SessionInfo
    var onDone: () -> Void

    var body: some View {
        List {
            if app.projects.isEmpty {
                EmptyHint(title: "没有项目", detail: "项目要在桌面端添加", systemImage: "folder")
            }
            ForEach(app.projects) { project in
                Button {
                    app.move(session, to: project)
                    onDone()
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(project.displayName).font(.body)
                        Text("\(project.device.name) · \(project.path)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .disabled(project.path == session.projectPath && project.device.id == session.device?.id)
            }
        }
        .navigationTitle(Phrases.key("session:action.move"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(Phrases.key("common:cancel")) { onDone() }
            }
        }
    }
}

struct NewSessionView: View {
    @EnvironmentObject private var app: AppModel
    var onCreated: (String?) -> Void

    @State private var title = ""
    @State private var target = ""
    @State private var customPath = ""
    @State private var customDevice = ""
    @State private var picking = false
    @State private var manualPath = ""

    private var projects: [ProjectInfo] { app.projects }

    var body: some View {
        Form {
            Section("名称") {
                TextField("新会话", text: $title)
            }
            Section {
                Picker("运行位置", selection: $target) {
                    Text("服务端容器").tag("")
                    ForEach(projects) { project in
                        Text("\(project.device.name) · \(project.displayName)").tag(project.id)
                    }
                }
            } header: {
                Text("在哪运行")
            } footer: {
                Text("手机没有自己的项目目录：要么在服务端容器里跑，要么放进某台在线电脑已有的项目。")
            }
            Section {
                if customPath.isEmpty {
                    Button {
                        picking = true
                    } label: {
                        Label("浏览并选择文件夹…", systemImage: "folder.badge.plus")
                    }
                    TextField("或者直接填那台机器上的路径", text: $manualPath)
                        .font(.system(.caption, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: manualPath) { _, value in
                            if !value.isEmpty { customPath = value; customDevice = app.serverDeviceId }
                        }
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(customPath).font(.system(.caption, design: .monospaced)).lineLimit(2)
                        HStack {
                            Text(app.deviceName(customDevice)).font(.caption2).foregroundStyle(.secondary)
                            Spacer()
                            Button("换一个") { picking = true }
                                .font(.caption)
                        }
                    }
                }
            } header: {
                Text("或者自己选一个文件夹")
            } footer: {
                Text(app.filesAvailable
                     ? "在服务端或某台在线电脑上浏览，选中哪个目录就在哪儿开会话。"
                     : "自选文件夹要用「服务凭据直连」，并且服务端支持文件面板。")
            }
            Section {
                Button {
                    if !customPath.isEmpty {
                        app.createSession(title: title, path: customPath, deviceId: customDevice)
                    } else {
                        let project = projects.first { $0.id == target }
                        app.createSession(title: title, project: project)
                    }
                    onCreated(nil)
                } label: {
                    Text("新建").frame(maxWidth: .infinity)
                }
                .disabled(!app.phase.isReady)
            }
            .sheet(isPresented: $picking) {
                FolderPickerView { path, device in
                    customPath = path
                    customDevice = device
                    picking = false
                }
            }
        }
        .navigationTitle("新建会话")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(Phrases.key("common:cancel")) { onCreated(nil) }
            }
        }
    }
}
