import SwiftUI
import UniformTypeIdentifiers

// MARK: 命令面板

struct CommandPalette: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var onOpenSession: (String) -> Void
    var onOpenFiles: () -> Void
    var onOpenTerminal: () -> Void
    var onOpenUsage: () -> Void
    var onNewSession: () -> Void

    private struct Row: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let icon: String
        let run: () -> Void
    }

    var body: some View {
        NavigationStack {
            List {
                if !actions.isEmpty {
                    Section("动作") {
                        ForEach(actions) { row in button(row) }
                    }
                }
                if !sessionRows.isEmpty {
                    Section("会话") {
                        ForEach(sessionRows) { row in button(row) }
                    }
                }
                if !messageRows.isEmpty {
                    Section("对话里的文字") {
                        ForEach(messageRows) { row in button(row) }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: Text("会话、项目、消息、命令"))
            .navigationTitle("命令")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Phrases.key("common:close")) { dismiss() }
                }
            }
        }
    }

    private func button(_ row: Row) -> some View {
        Button {
            row.run()
            dismiss()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: row.icon).frame(width: 22).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title).lineLimit(1)
                    if !row.subtitle.isEmpty {
                        Text(row.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
    }

    private var keyword: String { query.trimmingCharacters(in: .whitespaces) }

    private var actions: [Row] {
        var rows: [Row] = [
            Row(id: "new", title: "新建会话", subtitle: "", icon: "square.and.pencil") { onNewSession() },
            Row(id: "usage", title: "用量与额度", subtitle: "", icon: "chart.bar") { onOpenUsage() },
        ]
        if app.filesAvailable {
            rows.append(Row(id: "files", title: "文件面板", subtitle: "", icon: "folder") { onOpenFiles() })
        }
        if app.desktopCommandsAvailable {
            rows.append(Row(id: "terminal", title: "终端", subtitle: "", icon: "terminal") { onOpenTerminal() })
        }
        if let session = app.activeSession {
            rows.append(Row(id: "compact", title: "压缩上下文", subtitle: session.title,
                            icon: "rectangle.compress.vertical") { app.compact() })
        }
        guard !keyword.isEmpty else { return rows }
        return rows.filter { $0.title.contains(keyword) || $0.subtitle.contains(keyword) }
    }

    private var sessionRows: [Row] {
        app.sessions
            .filter { keyword.isEmpty
                || $0.title.localizedCaseInsensitiveContains(keyword)
                || $0.projectPath.localizedCaseInsensitiveContains(keyword) }
            .prefix(12)
            .map { session in
                Row(id: session.id, title: session.title,
                    subtitle: app.projectName(session), icon: "bubble.left.and.bubble.right") {
                    onOpenSession(session.id)
                }
            }
    }

    private var messageRows: [Row] {
        guard keyword.count >= 2 else { return [] }
        var rows: [Row] = []
        for session in app.sessions.prefix(20) {
            for turn in app.turns(session.id).suffix(20).reversed() {
                if let question = turn.question, question.text.contains(keyword) {
                    rows.append(Row(id: "q-\(question.id)", title: question.text.prefix(60) + "…",
                                    subtitle: "你 · " + session.title, icon: "person") {
                        onOpenSession(session.id)
                    })
                }
                if let answer = turn.answer, answer.text.contains(keyword) {
                    rows.append(Row(id: "a-\(answer.id)", title: String(answer.text.prefix(60)) + "…",
                                    subtitle: "Claude · " + session.title, icon: "sparkles") {
                        onOpenSession(session.id)
                    })
                }
                if rows.count >= 12 { return Array(rows.prefix(12)) }
            }
        }
        return Array(rows.prefix(12))
    }
}

// MARK: 审批收件箱

struct ApprovalInbox: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    var onOpenSession: (String) -> Void

    private var waiting: [SessionInfo] {
        app.sessions.filter { $0.activeRun?.status == "awaiting_approval" }
    }

    var body: some View {
        NavigationStack {
            List {
                if waiting.isEmpty {
                    EmptyHint(title: "没有等你处理的事", detail: "有会话在等你审批或回答时会出现在这里",
                              systemImage: "checkmark.circle")
                }
                ForEach(waiting) { session in
                    Button {
                        onOpenSession(session.id)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(session.title).font(.body.weight(.medium))
                            HStack(spacing: 6) {
                                Chip(text: session.activeRun?.waiting == "question"
                                     ? Phrases.key("nav:activity.question")
                                     : Phrases.key("nav:activity.approval"),
                                     systemImage: "hand.raised.fill", tint: Theme.warn)
                                Text(app.projectName(session)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle("等你处理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(Phrases.key("common:close")) { dismiss() }
                }
            }
        }
    }
}

// MARK: 用量

struct UsageView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var days = 7

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("范围", selection: $days) {
                        Text("24 小时").tag(1)
                        Text("7 天").tag(7)
                        Text("30 天").tag(30)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: days) { _, value in app.refreshUsage(days: value) }
                }
                if let report = app.usageReport {
                    Section("合计") {
                        InfoRow(title: "请求数", value: String(report.totalRequests))
                        InfoRow(title: "Token", value: fmt(report.totalTokens))
                        InfoRow(title: "等效费用", value: String(format: "$%.2f", report.totalCost))
                    }
                    if !report.days.isEmpty {
                        Section("每天") {
                            ForEach(report.days.suffix(14)) { day in
                                HStack {
                                    Text(Time.stamp(day.at)).font(.caption)
                                    Spacer()
                                    Text(fmt(day.tokens)).font(.caption.monospacedDigit())
                                    Text(String(format: "$%.2f", day.cost))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if !report.models.isEmpty {
                        Section("模型") {
                            ForEach(report.models, id: \.self) { model in
                                Text(model).font(.caption)
                            }
                        }
                    }
                } else {
                    Section { ProgressView() }
                }
            }
            .navigationTitle("用量")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Phrases.key("common:close")) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        app.refreshUsage(days: days)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .onAppear { app.refreshUsage(days: days) }
        }
    }

    private func fmt(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? "0"
    }
}

// MARK: CLAUDE.md

struct InstructionsView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TextEditor(text: $text)
                    .font(.system(.footnote, design: .monospaced))
                    .padding(8)
            }
            .navigationTitle("云端 CLAUDE.md")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Phrases.key("common:close")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Phrases.key("common:save")) {
                        app.saveInstructions(text)
                        dismiss()
                    }
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                app.loadInstructions()
            }
            .onChange(of: app.instructionsText) { _, value in
                if text.isEmpty { text = value }
            }
            .task {
                // 给请求一点时间
                try? await Task.sleep(nanoseconds: 600_000_000)
                if text.isEmpty { text = app.instructionsText }
            }
        }
    }
}

// MARK: CLI 设置

struct CliSettingsView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var local: [String: Bool] = [:]
    @State private var loaded = false
    @State private var ttl = "5m"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    toggle("自动压缩", key: "autoCompactEnabled")
                    toggle("总是思考", key: "alwaysThinkingEnabled")
                    toggle("显示思考摘要", key: "showThinkingSummaries")
                    toggle("快速模式", key: "fastMode")
                    toggle("自动记忆", key: "autoMemoryEnabled")
                    toggle("检查点", key: "fileCheckpointingEnabled")
                    toggle("Artifact 工具", key: "enableArtifact")
                    toggle("工具搜索", key: "toolSearch")
                } footer: {
                    Text("这些是服务端 Claude Code 自己的设置，改了会影响那里所有的会话。")
                }
                Section("提示缓存") {
                    Picker("缓存时长", selection: $ttl) {
                        Text("5 分钟").tag("5m")
                        Text("1 小时").tag("1h")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: ttl) { _, value in
                        app.updateCliSetting("promptCacheTtl", value)
                    }
                }
            }
            .navigationTitle("Claude Code 设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Phrases.key("common:close")) { dismiss() }
                }
            }
            .onAppear {
                app.loadCliSettings()
                if !loaded { seed() }
            }
            .onChange(of: app.cliSettings.object?.count ?? 0) { _, _ in
                if !loaded { seed() }
            }
        }
    }

    private func seed() {
        if let value = app.cliSettings.text("promptCacheTtl") { ttl = value }
        guard let values = app.cliSettings.object else { return }
        var seeded: [String: Bool] = [:]
        for (key, value) in values { seeded[key] = value.boolean ?? false }
        local = seeded
        loaded = true
    }

    private func toggle(_ title: String, key: String) -> some View {
        Toggle(title, isOn: Binding(
            get: { local[key] ?? (app.cliSettings.bool(key) ?? false) },
            set: { value in
                local[key] = value
                app.updateCliSetting(key, value)
            }
        ))
    }
}

// MARK: 定时任务

struct SchedulesView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var adding = false
    @State private var prompt = ""
    @State private var time = Date()
    @State private var sessionId = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(app.schedules.items) { schedule in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(schedule.timeText).font(.body.monospacedDigit())
                                Chip(text: schedule.weekdayText, tint: .secondary)
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { schedule.enabled },
                                    set: { app.schedules.setEnabled(schedule.id, $0) }
                                ))
                                .labelsHidden()
                            }
                            Text(schedule.sessionTitle).font(.caption).foregroundStyle(.secondary)
                            Text(schedule.prompt).font(.caption2).foregroundStyle(.tertiary).lineLimit(2)
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                app.schedules.remove(schedule.id)
                            } label: {
                                Label(Phrases.key("session:action.delete"), systemImage: "trash")
                            }
                        }
                    }
                } footer: {
                    Text("到点把这段话发进会话。App 没在前台时会错过，下一次回前台补发一次（只补 30 分钟内）。")
                }
                Section {
                    Button("新建定时任务") { adding = true }
                        .disabled(app.sessions.isEmpty)
                }
            }
            .navigationTitle("定时任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Phrases.key("common:close")) { dismiss() }
                }
            }
            .sheet(isPresented: $adding) {
                NavigationStack {
                    Form {
                        Section("时间") {
                            DatePicker("每天", selection: $time, displayedComponents: .hourAndMinute)
                        }
                        Section("发到哪个会话") {
                            Picker("会话", selection: $sessionId) {
                                ForEach(app.sessions) { session in
                                    Text(session.title).tag(session.id)
                                }
                            }
                        }
                        Section("发什么") {
                            TextField("例如：看一下今天的 CI 结果，有问题就修", text: $prompt, axis: .vertical)
                                .lineLimit(2...5)
                        }
                        Section {
                            Button("保存") {
                                let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
                                if let session = app.sessions.first(where: { $0.id == sessionId })
                                    ?? app.sessions.first {
                                    app.addSchedule(session: session, prompt: prompt,
                                                    hour: parts.hour ?? 9, minute: parts.minute ?? 0)
                                }
                                adding = false
                                prompt = ""
                            }
                            .disabled(prompt.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                    .navigationTitle("新建")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(Phrases.key("common:cancel")) { adding = false }
                        }
                    }
                    .onAppear { if sessionId.isEmpty { sessionId = app.sessions.first?.id ?? "" } }
                }
            }
        }
    }
}

// MARK: 插件

struct PluginsView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var installing = false
    @State private var showPicker = false
    @State private var picked: URL?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        showPicker = true
                    } label: {
                        Label("从文件安装插件…", systemImage: "plus.circle")
                    }
                    .disabled(!app.filesAvailable || installing)
                } footer: {
                    Text(app.filesAvailable
                         ? "把 .mjs / .js 传到服务端数据目录的 plugins/ 下；服务端下次扫描时生效。"
                         : "装插件要用「服务凭据直连」，并且服务端支持文件面板。")
                }
                if app.plugins.isEmpty {
                    EmptyHint(title: "没有插件", detail: "插件在服务端的 plugins 目录里", systemImage: "puzzlepiece")
                }
                ForEach(app.plugins) { plugin in
                    Toggle(isOn: Binding(
                        get: { plugin.enabled },
                        set: { app.setPlugin(plugin.id, enabled: $0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(plugin.name)
                            if let detail = plugin.detail {
                                Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Text(plugin.id).font(.caption2.monospaced()).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .navigationTitle("插件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Phrases.key("common:close")) { dismiss() }
                }
            }
            .fileImporter(isPresented: $showPicker, allowedContentTypes: [.item]) { result in
                guard case .success(let url) = result else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else { return }
                installing = true
                Task {
                    _ = await app.installPlugin(data, name: url.lastPathComponent)
                    installing = false
                }
            }
        }
    }
}

// MARK: 任务清单

struct TaskListCard: View {
    let tasks: [TaskRef]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "checklist").font(.caption2)
                Text(Phrases.key("session:tasks.label")).font(.caption.weight(.medium))
                Spacer()
                Text("\(tasks.count)").font(.caption2).foregroundStyle(.secondary)
            }
            .foregroundStyle(.secondary)
            ForEach(tasks) { task in
                HStack(spacing: 6) {
                    Image(systemName: "circle")
                        .font(.system(size: 8))
                        .foregroundStyle(.tertiary)
                    Text(task.description.isEmpty ? task.kind : task.description)
                        .font(.caption)
                        .lineLimit(1)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: 锁屏

struct LockOverlay: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        VStack(spacing: 16) {
            Mark(size: 64)
            Text("CC Desk 已上锁").font(.headline)
            if let error = app.lock.error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            Button("解锁") { app.lock.unlock() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            Text("如果没反应：确认这台 iPhone 已经在「设置 → 面容 ID 与密码」里录过面容或密码")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .onAppear { app.lock.unlock() }
    }
}
