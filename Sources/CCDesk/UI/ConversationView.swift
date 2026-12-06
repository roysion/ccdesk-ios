import SwiftUI

struct ConversationView: View {
    @EnvironmentObject private var app: AppModel
    let sessionId: String

    @State private var draft = ""
    @State private var follow = true
    @State private var renaming = false
    @State private var renameText = ""
    @State private var confirmingDelete = false
    @State private var showQuota = false
    @State private var showStats = false
    @State private var exporting = false
    @State private var moving = false
    @State private var shareURL: URL?
    @State private var showTerminal = false
    @State private var showFiles = false
    @State private var pageCount = 30
    @State private var chunk = 30

    private let bottomID = "bottom"

    private var session: SessionInfo? { app.session(sessionId) }
    private var turns: [Turn] { app.turns(sessionId) }
    private var state: HistoryState { app.history(sessionId) }

    var body: some View {
        VStack(spacing: 0) {
            conversation
            Composer(sessionId: sessionId, draft: $draft)
        }
        .navigationTitle(session?.title ?? Phrases.key("session:empty.title"))
        .navigationBarTitleDisplayMode(.inline)
        .dynamicTypeSize(app.prefs.value.fontScale > 1.15 ? .xLarge : (app.prefs.value.fontScale > 1.0 ? .large : .medium))
        .toolbar { toolbarItems }
        .onAppear { app.open(sessionId: sessionId) }
        .alert(Phrases.key("session:rename.title"), isPresented: $renaming) {
            TextField(Phrases.key("session:rename.name"), text: $renameText)
            Button(Phrases.key("common:cancel"), role: .cancel) {}
            Button(Phrases.key("common:save")) {
                if let session { app.rename(session, to: renameText) }
            }
        }
        .confirmationDialog(
            Phrases.key("session:delete.question", ["title": session?.title ?? ""]),
            isPresented: $confirmingDelete,
            titleVisibility: .visible
        ) {
            Button(Phrases.key("session:delete.confirm"), role: .destructive) {
                if let session { app.delete(session) }
            }
            Button(Phrases.key("common:cancel"), role: .cancel) {}
        }
        .confirmationDialog("导出 Markdown", isPresented: $exporting, titleVisibility: .visible) {
            Button("只有问答") { export(includeWork: false) }
            Button("问答和过程") { export(includeWork: true) }
            Button(Phrases.key("common:cancel"), role: .cancel) {}
        }
        .sheet(isPresented: $showQuota) { NavigationStack { QuotaView() } }
        .sheet(isPresented: $showTerminal) { TerminalView() }
        .sheet(isPresented: $showFiles) { NavigationStack { FilesView(session: app.files, lockTarget: true) } }
        .sheet(isPresented: $showStats) {
            if let session { NavigationStack { SessionStatsView(session: session) } }
        }
        .sheet(isPresented: $moving) {
            if let session { NavigationStack { MoveSessionView(session: session) { moving = false } } }
        }
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let shareURL { ShareSheet(items: [shareURL]) }
        }
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        SessionHeaderBar(session: session)
                        if let tasks = app.tasks[sessionId], !tasks.isEmpty {
                            TaskListCard(tasks: tasks)
                        }
                        if state.hasEarlier {
                            Button {
                                app.loadEarlier()
                            } label: {
                                HStack(spacing: 6) {
                                    if state.loadingEarlier { ProgressView().controlSize(.small) }
                                    Text(state.loadingEarlier
                                         ? Phrases.key("session:history.loading")
                                         : Phrases.key("session:history.loadEarlier"))
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        if turns.count > pageCount {
                            Button {
                                pageCount += 30
                            } label: {
                                Text("显示更早的 \(turns.count - pageCount) 轮")
                                    .font(.footnote)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                        ForEach(visibleTurns) { turn in
                            TurnView(turn: turn)
                        }
                        if turns.isEmpty && !state.loaded {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(app.isLoadingHistory(sessionId) ? "正在读取历史…" : "还没有内容")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                        }
                        if turns.isEmpty && state.loaded {
                            EmptyHint(
                                title: Phrases.key("session:empty.title"),
                                detail: "在下面写一句话就开始",
                                systemImage: "text.bubble"
                            )
                        }
                        Color.clear.frame(height: 1).id(bottomID)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                }
                .scrollDismissesKeyboard(.immediately)
                .refreshable { await loadOlder() }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 14).onChanged { value in
                        if value.translation.height > 24 { follow = false }
                    }
                )
                .onChange(of: signature) { _, _ in
                    guard follow else { return }
                    withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(bottomID, anchor: .bottom) }
                }
                .onChange(of: sessionId) { _, _ in
                    follow = true
                    app.open(sessionId: sessionId)
                    proxy.scrollTo(bottomID, anchor: .bottom)
                }
                .overlay(alignment: .trailing) {
                    if turns.count > 4 {
                        ScrollIndexBar(turns: turns) { index in
                            let target = visibleTurns[min(index, visibleTurns.count - 1)]
                            withAnimation(.easeOut(duration: 0.15)) {
                                proxy.scrollTo(target.id, anchor: .top)
                            }
                        }
                        .frame(width: 34)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !follow {
                        Button {
                            follow = true
                            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(bottomID, anchor: .bottom) }
                        } label: {
                            Label(Phrases.key("session:toEnd"), systemImage: "arrow.down")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(.thinMaterial, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 14)
                        .padding(.bottom, 12)
                    }
                }
            }
    }

    /// 下拉：先把手上的回合多显示一批，手上没有了才向服务端要更早的。
    private func loadOlder() async {
        if pageCount < turns.count {
            pageCount += chunk
            return
        }
        app.loadEarlier()
        try? await Task.sleep(nanoseconds: 1_500_000_000)
    }

    private func export(includeWork: Bool) {
        guard let session, let url = app.exportFile(session, includeWork: includeWork) else { return }
        shareURL = url
    }

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                menuBasics
                menuTools
                menuDesktop
                menuDanger
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    @ViewBuilder
    private var menuBasics: some View {
        if let session {
            Button { renameText = session.title; renaming = true } label: {
                Label(Phrases.key("session:action.rename"), systemImage: "pencil")
            }
            Button { app.compact() } label: {
                Label(Phrases.key("session:composer.compact"), systemImage: "rectangle.compress.vertical")
            }
            Button { app.mute(session, muted: !session.muted) } label: {
                Label(Phrases.key(session.muted ? "nav:unmute" : "nav:mute"),
                      systemImage: session.muted ? "bell" : "bell.slash")
            }
        }
    }

    @ViewBuilder
    private var menuTools: some View {
        if let session {
            Menu {
                ForEach([20, 30, 50, 100], id: \.self) { size in
                    Button {
                        chunk = size
                    } label: {
                        if chunk == size {
                            Label("每次 \(size) 轮", systemImage: "checkmark")
                        } else {
                            Text("每次 \(size) 轮")
                        }
                    }
                }
            } label: {
                Label("下拉时载入", systemImage: "arrow.up.arrow.down")
            }
            Button { app.openFiles(for: session); showFiles = true } label: {
                Label("文件", systemImage: "folder")
            }
            Button { exporting = true } label: {
                Label(Phrases.key("session:action.export"), systemImage: "square.and.arrow.up")
            }
            Button { showStats = true } label: {
                Label(Phrases.key("session:stats.session"), systemImage: "chart.bar.xaxis")
            }
            Button { showQuota = true } label: {
                Label(Phrases.key("account:quota.openUsage"), systemImage: "gauge")
            }
            Button { app.openTerminal(); showTerminal = true } label: {
                Label("终端", systemImage: "terminal")
            }
        }
    }

    @ViewBuilder
    private var menuDesktop: some View {
        if let session, app.desktopCommandsAvailable {
            Button { app.fork(session) } label: {
                Label(Phrases.key("session:action.fork"), systemImage: "arrow.triangle.branch")
            }
            Button { moving = true } label: {
                Label(Phrases.key("session:action.move"), systemImage: "folder")
            }
        }
    }

    @ViewBuilder
    private var menuDanger: some View {
        if session != nil {
            Divider()
            Button(role: .destructive) { confirmingDelete = true } label: {
                Label(Phrases.key("session:action.delete"), systemImage: "trash")
            }
        }
    }

    /// 只渲染最后一段，长会话不再一次铺几千个视图。
    private var visibleTurns: [Turn] {
        turns.count > pageCount ? Array(turns.suffix(pageCount)) : turns
    }

    /// 需要重画的信号：版本号 + 回合数 + 最后一段文本长度 + 已落库的最大 sequence。
    private var signature: String {
        let revision = app.revision
        var text = 0
        if let last = turns.last {
            text = last.answer?.text.count ?? 0
            for step in last.steps { for item in step.items { text += item.text.count } }
        }
        return "\(revision)-\(turns.count)-\(text)-\(state.lastSequence)"
    }
}

/// 顶部的会话元信息：哪台电脑、哪个项目、什么模式。
struct SessionHeaderBar: View {
    let session: SessionInfo?

    var body: some View {
        if let session {
            HStack(spacing: 8) {
                Image(systemName: "desktopcomputer")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(session.projectPath)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Chip(text: Phrases.key("session:mode.\(session.permissionMode).name"), tint: Theme.accent)
                if let model = session.model {
                    Chip(text: model, tint: .secondary)
                }
            }
        }
    }
}

struct TurnView: View {
    @EnvironmentObject private var app: AppModel
    let turn: Turn
    @State private var expanded = false

    private var foldable: Bool {
        turn.steps.contains { step in
            switch step {
            case .work: return true
            case .item(let item): return item.kind == .assistant
            }
        }
    }

    private var collapsed: Bool {
        guard app.prefs.value.compactTurns else { return false }
        return turn.endedAt != nil && foldable && !expanded && turn.pendingApproval == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let question = turn.question, !question.continued {
                UserBubble(item: question)
            } else if turn.question != nil {
                Chip(text: Phrases.key("session:note.continued"), systemImage: "arrow.clockwise")
            }

            if collapsed {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { expanded = true }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                        Text(summary).font(.caption)
                        Spacer()
                    }
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
                    .rowTapArea()
                }
                .buttonStyle(.plain)
            } else {
                ForEach(turn.steps) { step in
                    StepView(step: step)
                }
            }

            if let answer = turn.answer {
                VStack(alignment: .leading, spacing: 6) {
                    MarkdownText(text: answer.text)
                    if app.prefs.value.speakReplies {
                        Button {
                            app.speaker.speak(answer.text)
                        } label: {
                            Label("朗读", systemImage: "speaker.wave.2")
                                .font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                }
            }

            if let stats = turn.stats {
                Text(statLine(stats))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            ForEach(turn.notices) { notice in
                NoticeLine(item: notice)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summary: String {
        var parts: [String] = []
        if let outcome = turn.outcome {
            parts.append(Phrases.key("session:turn.\(outcome)"))
        } else if turn.endedAt != nil {
            parts.append(Phrases.key("session:turn.spent", ["span": Time.span(turn.duration)]))
        }
        if turn.tools > 0 {
            parts.append(Phrases.key("session:turn.steps", ["count": String(turn.tools)]))
        }
        if !turn.notices.isEmpty {
            parts.append(Phrases.key("session:turn.notes", ["count": String(turn.notices.count)]))
        }
        return parts.isEmpty ? Phrases.key("common:expand") : parts.joined(separator: " · ")
    }

    private func statLine(_ stats: TurnStats) -> String {
        var parts: [String] = []
        if stats.outputTokens + stats.inputTokens > 0 {
            parts.append("\(Int(stats.outputTokens + stats.inputTokens)) tok")
        }
        if let first = stats.ttftMs, first > 0 {
            parts.append(Phrases.key("account:stat.ttftShort", ["time": Time.span(first)]))
        }
        if let speed = stats.outputPerSecond, speed > 0 {
            parts.append(Phrases.key("account:stat.speedShort", ["speed": String(format: "%.0f", speed)]))
        }
        return parts.joined(separator: " · ")
    }
}

struct StepView: View {
    let step: Step

    var body: some View {
        switch step {
        case .item(let item):
            ItemView(item: item)
        case .work(_, let items):
            WorkGroupView(items: items)
        }
    }
}

struct ItemView: View {
    @EnvironmentObject private var app: AppModel
    let item: Item

    var body: some View {
        switch item.kind {
        case .assistant:
            MarkdownText(text: item.text)
        case .thinking:
            if app.prefs.value.showThinking { ThinkingRow(item: item) }
        case .note:
            Text(item.text)
                .font(.caption)
                .foregroundStyle(.secondary)
        case .compact:
            NoticeLine(item: Item(
                id: item.id,
                kind: .notice,
                runId: item.runId,
                at: item.at,
                text: item.doneAt == nil
                    ? Phrases.key("session:compact.running")
                    : Phrases.key("session:compact.done")
            ))
        case .tool:
            VStack(alignment: .leading, spacing: 8) {
                ToolRowView(item: item, live: item.endedAt == nil && item.state == .running)
                if item.endedAt != nil {
                    ArtifactCard(item: item)
                }
            }
        case .notice:
            NoticeLine(item: item)
        case .user:
            UserBubble(item: item)
        }
    }
}

struct WorkGroupView: View {
    let items: [Item]
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { open.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Text(label).font(.caption)
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .rowTapArea()
            }
            .buttonStyle(.plain)

            if open {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(items) { item in
                        ItemView(item: item)
                    }
                }
                .padding(.leading, 8)
                .padding(.vertical, 4)
            }
        }
        .padding(.vertical, 2)
    }

    private var label: String {
        if items.contains(where: { $0.state == .approval }) {
            return items.contains(where: { $0.isQuestion })
                ? Phrases.key("session:work.waitingAnswer")
                : Phrases.key("session:work.waitingApproval")
        }
        let tools = items.filter { $0.kind == .tool }
        if tools.isEmpty { return Phrases.key("session:work.thought") }
        if tools.contains(where: { $0.endedAt == nil && $0.state == .running }) {
            return Phrases.key("session:run.running")
        }
        return Phrases.key("session:turn.steps", ["count": String(tools.count)])
    }
}

struct ThinkingRow: View {
    let item: Item
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { open.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "brain").font(.system(size: 10))
                    Text(Phrases.key("session:tool.thinking")).font(.caption)
                    Spacer()
                }
                .foregroundStyle(.tertiary)
                .rowTapArea()
            }
            .buttonStyle(.plain)
            if open {
                MarkdownText(text: item.text, style: .footnote, secondary: true)
            }
        }
    }
}

struct NoticeLine: View {
    let item: Item

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: item.isError ? "exclamationmark.triangle.fill" : "info.circle")
                .font(.system(size: 10))
            Text(item.text).font(.caption)
        }
        .foregroundStyle(item.isError ? Theme.danger : Color.secondary)
    }
}

struct UserBubble: View {
    let item: Item

    var body: some View {
        HStack {
            Spacer(minLength: 36)
            VStack(alignment: .trailing, spacing: 4) {
                Text(item.text)
                    .font(.body)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Theme.accent.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .textSelection(.enabled)
                if let delivery = item.delivery, delivery != "received" {
                    Text(Phrases.key("session:delivery.\(delivery)"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }
}

/// 右侧细条：按住拖动按比例跳到某一轮，浮出该轮提问的预览。
struct ScrollIndexBar: View {
    let turns: [Turn]
    var onSeek: (Int) -> Void

    @State private var index: Int?
    @State private var lastFired = -1

    var body: some View {
        GeometryReader { geometry in
            let height = max(1, geometry.size.height)
            ZStack(alignment: .trailing) {
                Capsule()
                    .fill(Color.secondary.opacity(0.15))
                    .frame(width: 3)
                Capsule()
                    .fill(Theme.accent.opacity(0.75))
                    .frame(width: 3, height: max(28, height / CGFloat(max(1, turns.count)) * 3))
                    .offset(y: thumb(height))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let ratio = min(max(0, value.location.y / height), 0.999)
                        let target = min(turns.count - 1, Int(ratio * CGFloat(turns.count)))
                        index = target
                        if target != lastFired {
                            lastFired = target
                            onSeek(target)
                        }
                    }
                    .onEnded { _ in
                        Task {
                            try? await Task.sleep(nanoseconds: 1_400_000_000)
                            index = nil
                            lastFired = -1
                        }
                    }
            )
            .overlay(alignment: .topTrailing) {
                if let index, index < turns.count {
                    preview(for: turns[index])
                        .offset(y: max(0, min(height - 60, height * CGFloat(index) / CGFloat(max(1, turns.count)))))
                        .transition(.opacity)
                }
            }
        }
    }

    private func thumb(_ height: CGFloat) -> CGFloat {
        guard !turns.isEmpty else { return 0 }
        let ratio = CGFloat(index ?? 0) / CGFloat(max(1, turns.count))
        return max(0, min(height - 30, height * ratio))
    }

    private func preview(for turn: Turn) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(turnTime(turn))
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(question(turn))
                .font(.caption2)
                .lineLimit(3)
        }
        .padding(8)
        .frame(width: 190, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .offset(x: -190)
    }

    private func question(_ turn: Turn) -> String {
        if let text = turn.question?.text, !text.isEmpty { return text }
        if let answer = turn.answer?.text, !answer.isEmpty { return String(answer.prefix(80)) }
        return "第 \(turns.firstIndex(where: { $0.id == turn.id }).map { $0 + 1 } ?? 1) 轮"
    }

    private func turnTime(_ turn: Turn) -> String {
        turn.endedAt != nil ? Time.stamp(turn.startedAt) : "进行中"
    }
}