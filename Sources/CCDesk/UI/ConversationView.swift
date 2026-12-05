import SwiftUI

struct ConversationView: View {
    @EnvironmentObject private var app: AppModel
    let sessionId: String

    @State private var draft = ""
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var confirmingDelete = false
    @State private var showQuota = false

    private let bottomID = "bottom"

    private var session: SessionInfo? { app.session(sessionId) }
    private var turns: [Turn] { app.turns(sessionId) }
    private var state: HistoryState { app.history(sessionId) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if state.hasEarlier {
                            Button {
                                app.loadEarlier()
                            } label: {
                                HStack {
                                    if state.loadingEarlier { ProgressView().controlSize(.small) }
                                    Text(state.loadingEarlier
                                         ? Phrases.key("session:history.loading")
                                         : Phrases.key("session:history.loadEarlier"))
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .padding(.bottom, 4)
                        }
                        ForEach(turns) { turn in
                            TurnView(turn: turn, sessionId: sessionId)
                        }
                        Color.clear.frame(height: 1).id(bottomID)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
                .onChange(of: signature) { _, _ in
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(bottomID, anchor: .bottom)
                    }
                }
                .onChange(of: sessionId) { _, _ in
                    app.open(sessionId: sessionId)
                }
                .onAppear {
                    app.open(sessionId: sessionId)
                    proxy.scrollTo(bottomID, anchor: .bottom)
                }
            }
            Composer(sessionId: sessionId, draft: $draft)
        }
        .navigationTitle(session?.title ?? Phrases.key("session:empty.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let session {
                        Section {
                            Button {
                                newTitle = session.title
                                renaming = true
                            } label: {
                                Label(Phrases.key("session:action.rename"), systemImage: "pencil")
                            }
                            Button {
                                app.compact()
                            } label: {
                                Label(Phrases.key("session:composer.compact"), systemImage: "rectangle.compress.vertical")
                            }
                            Button {
                                app.mute(session, muted: !session.muted)
                            } label: {
                                Label(Phrases.key(session.muted ? "nav:unmute" : "nav:mute"),
                                      systemImage: session.muted ? "bell" : "bell.slash")
                            }
                        }
                        Section {
                            Button(role: .destructive) {
                                confirmingDelete = true
                            } label: {
                                Label(Phrases.key("session:action.delete"), systemImage: "trash")
                            }
                        }
                    }
                    Section {
                        Button {
                            showQuota = true
                        } label: {
                            Label(Phrases.key("account:quota.openUsage"), systemImage: "chart.bar")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .alert(Phrases.key("session:rename.title"), isPresented: $renaming) {
            TextField(Phrases.key("session:rename.name"), text: $newTitle)
            Button(Phrases.key("common:cancel"), role: .cancel) {}
            Button(Phrases.key("common:save")) {
                if let session { app.rename(session, to: newTitle) }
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
        .sheet(isPresented: $showQuota) {
            NavigationStack { QuotaView() }
        }
    }

    /// 内容变了的信号：回合数 + 最后一段文本长度。
    private var signature: String {
        let last = turns.last
        let text = last?.answer?.text.count ?? last?.steps.last?.items.last?.text.count ?? 0
        let live = app.history(sessionId).lastSequence
        return "\(turns.count)-\(text)-\(live)"
    }
}

struct TurnView: View {
    @EnvironmentObject private var app: AppModel
    let turn: Turn
    let sessionId: String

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
        turn.endedAt != nil && foldable && !expanded && turn.pendingApproval == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let question = turn.question, !question.continued {
                UserBubble(item: question)
            } else if turn.question != nil {
                Text(Phrases.key("session:note.continued"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if collapsed {
                summaryRow
            } else {
                ForEach(turn.steps) { step in
                    StepView(step: step, sessionId: sessionId)
                }
            }

            if let answer = turn.answer {
                MarkdownText(text: answer.text)
            }

            if let stats = turn.stats {
                Text(statLine(stats))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            ForEach(turn.notices) { notice in
                NoticeLine(item: notice)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summaryRow: some View {
        Button {
            expanded = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(summaryText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .contentShape(Rectangle())
            .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
    }

    private var summaryText: String {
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
    let sessionId: String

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
            ThinkingRow(item: item)
        case .note:
            Text(item.text)
                .font(.caption)
                .foregroundStyle(.secondary)
        case .compact:
            Text(item.doneAt == nil ? Phrases.key("session:compact.running") : Phrases.key("session:compact.done"))
                .font(.caption)
                .foregroundStyle(.secondary)
        case .tool:
            ToolRowView(item: item, live: item.endedAt == nil && item.state == .running)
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
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Text(label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(items) { item in
                        ItemView(item: item)
                    }
                }
                .padding(.leading, 10)
            }
        }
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
                    Image(systemName: "brain")
                        .font(.caption2)
                    Text(Phrases.key("session:tool.thinking"))
                        .font(.caption)
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                MarkdownText(text: item.text, size: .footnote, secondary: true)
            }
        }
    }
}

struct NoticeLine: View {
    let item: Item

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: item.isError ? "exclamationmark.triangle" : "info.circle")
                .font(.caption2)
            Text(item.text)
                .font(.caption)
        }
        .foregroundStyle(item.isError ? Theme.danger : Color.secondary)
    }
}

struct UserBubble: View {
    let item: Item

    var body: some View {
        HStack {
            Spacer(minLength: 40)
            VStack(alignment: .trailing, spacing: 4) {
                Text(item.text)
                    .font(.body)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                if let delivery = item.delivery, delivery != "received" {
                    Text(Phrases.key("session:delivery.\(delivery)"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
