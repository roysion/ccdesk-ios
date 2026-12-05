import SwiftUI
import UIKit

struct ToolRowView: View {
    @EnvironmentObject private var app: AppModel
    let item: Item
    let live: Bool

    @State private var open = false
    @State private var shareURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { open.toggle() }
            } label: {
                header
            }
            .buttonStyle(.plain)
            .contextMenu {
                if let output = item.output, !output.isEmpty {
                    Button {
                        saveAsFile(output)
                    } label: {
                        Label("保存输出为文件", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        UIPasteboard.general.string = output
                    } label: {
                        Label("拷贝输出", systemImage: "doc.on.doc")
                    }
                }
                if !item.toolInput.isEmpty {
                    Button {
                        UIPasteboard.general.string = item.toolInput
                    } label: {
                        Label("拷贝入参", systemImage: "curlybraces")
                    }
                }
            }
            .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
                if let shareURL { ShareSheet(items: [shareURL]) }
            }

            if open || item.state == .approval || item.isPlan || item.isQuestion {
                details
            }
            if item.state == .approval && !item.resolved {
                ApprovalActions(item: item)
            }
        }
        .padding(.vertical, 2)
    }

    private var header: some View {
        HStack(spacing: 8) {
            if live {
                ProgressView().controlSize(.mini).frame(width: 14)
            } else {
                Image(systemName: ToolCategory(item.toolName).icon)
                    .font(.caption)
                    .foregroundStyle(item.state == .denied || item.state == .failed ? Theme.danger : .secondary)
                    .frame(width: 14)
            }
            Text(ToolText.verb(item, running: live))
                .font(.subheadline)
                .foregroundStyle(.primary)
            Text(ToolText.subject(item))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            if let span = duration {
                Text(span)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(open ? 90 : 0))
        }
        .contentShape(Rectangle())
    }

    private var duration: String? {
        if let ended = item.endedAt, let span = Time.between(item.at, ended) {
            return Time.span(span)
        }
        if live, let span = Time.between(item.at, ISO.now()) { return Time.span(span) }
        if let seconds = item.elapsedSeconds { return Time.span(seconds * 1000) }
        return nil
    }

    @ViewBuilder
    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            if app.prefs.value.showToolInput, !item.toolInput.isEmpty, item.toolInput != "{}" {
                OutputBlock(text: item.toolInput, maxHeight: 160)
            }
            if let liveOutput = item.liveOutput, item.output == nil, !liveOutput.isEmpty {
                OutputBlock(text: liveOutput)
            }
            if let output = item.output, !output.isEmpty {
                if let code = item.exitCode, code != 0 {
                    Text("退出码 \(code)")
                        .font(.caption2)
                        .foregroundStyle(Theme.danger)
                }
                if let plan = planText, item.isPlan {
                    MarkdownText(text: plan)
                } else {
                    OutputBlock(text: output)
                }
            }
        }
        .padding(.leading, 22)
    }

    private func saveAsFile(_ text: String) {
        let name = "\(item.toolName)-output"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(name.replacingOccurrences(of: "/", with: "-"))
            .appendingPathExtension("txt")
        if (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil { shareURL = url }
    }

    private var planText: String? {
        guard item.isPlan else { return nil }
        return JSONValue.parse(item.toolInput)?.text("plan")
    }
}

/// 审批区：普通工具是允许/拒绝，提问是选项，计划是模式选择。
struct ApprovalActions: View {
    @EnvironmentObject private var app: AppModel
    let item: Item

    var body: some View {
        if item.isQuestion {
            QuestionCard(item: item)
        } else if item.isPlan, JSONValue.parse(item.toolInput)?.text("plan") != nil {
            PlanCard(item: item)
        } else {
            ToolApproval(item: item)
        }
    }
}

struct ToolApproval: View {
    @EnvironmentObject private var app: AppModel
    let item: Item
    @State private var answered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if item.safetyCheck || item.approvalReason != nil {
                VStack(alignment: .leading, spacing: 4) {
                    if item.safetyCheck {
                        Label(Phrases.key("session:approval.safety"), systemImage: "shield.lefthalf.filled")
                            .font(.caption)
                            .foregroundStyle(Theme.warn)
                    }
                    if let reason = item.approvalReason, !reason.isEmpty {
                        Text(reason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let deadline = item.deadline {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack(spacing: 8) {
                        Text(Phrases.key("session:approval.countdown", ["time": remaining(deadline, context.date)]))
                            .font(.caption)
                            .foregroundStyle(Theme.warn)
                        Button(Phrases.key("session:approval.hold")) {
                            app.hold(approval: item)
                        }
                        .font(.caption)
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    app.reply(approval: item, allowed: false)
                    answered = true
                } label: {
                    Label(Phrases.key("session:approval.deny"), systemImage: "xmark")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(Theme.danger)

                Button {
                    app.reply(approval: item, allowed: true)
                    answered = true
                } label: {
                    Label(Phrases.key("session:approval.allow"), systemImage: "checkmark")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
            .disabled(answered)
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.leading, 22)
    }

    private func remaining(_ deadline: Date, _ now: Date) -> String {
        let seconds = max(0, Int(deadline.timeIntervalSince(now).rounded(.up)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

// MARK: 提问

struct QuestionSpec: Identifiable {
    struct Option: Identifiable {
        let id = UUID()
        let label: String
        let detail: String?
    }

    let id = UUID()
    let question: String
    let header: String?
    let multiSelect: Bool
    let options: [Option]
}

enum QuestionParser {
    static func parse(_ input: String) -> [QuestionSpec] {
        guard let value = JSONValue.parse(input),
              let questions = value.list("questions")
        else { return [] }
        return questions.compactMap { raw in
            guard let question = raw.text("question") else { return nil }
            let options = (raw.list("options") ?? []).compactMap { option -> QuestionSpec.Option? in
                guard let label = option.text("label") else { return nil }
                return QuestionSpec.Option(label: label, detail: option.text("description"))
            }
            return QuestionSpec(
                question: question,
                header: raw.text("header"),
                multiSelect: raw.bool("multiSelect") ?? false,
                options: options
            )
        }
    }
}

struct QuestionCard: View {
    @EnvironmentObject private var app: AppModel
    let item: Item

    @State private var chosen: [String: Set<String>] = [:]
    @State private var custom: [String: String] = [:]
    @State private var answered = false

    private var specs: [QuestionSpec] { QuestionParser.parse(item.toolInput) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if item.safetyCheck, let reason = item.approvalReason {
                Text(reason).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(specs) { spec in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        if let header = spec.header, !header.isEmpty {
                            Text(header).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(spec.question).font(.subheadline.weight(.medium))
                        if spec.multiSelect {
                            Text(Phrases.key("session:question.multiple"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(spec.options) { option in
                        optionRow(spec: spec, option: option)
                    }
                    TextField(Phrases.key("session:question.other"), text: binding(custom: spec.question))
                        .textFieldStyle(.roundedBorder)
                        .font(.subheadline)
                }
            }
            HStack(spacing: 10) {
                Button {
                    app.reply(approval: item, allowed: false)
                    answered = true
                } label: {
                    Label(Phrases.key("session:question.skip"), systemImage: "xmark")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(Theme.danger)

                Button {
                    app.reply(approval: item, allowed: true, answers: answers)
                    answered = true
                } label: {
                    Label(Phrases.key("session:question.submit"), systemImage: "checkmark")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!complete || answered)
            }
            .controlSize(.large)
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.leading, 22)
    }

    private func optionRow(spec: QuestionSpec, option: QuestionSpec.Option) -> some View {
        let selected = chosen[spec.question]?.contains(option.label) ?? false
        return Button {
            var set = chosen[spec.question] ?? []
            if spec.multiSelect {
                if selected { set.remove(option.label) } else { set.insert(option.label) }
            } else {
                set = [option.label]
                custom[spec.question] = ""
            }
            chosen[spec.question] = set
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: selected ? (spec.multiSelect ? "checkmark.square" : "largecircle.fill.circle") : (spec.multiSelect ? "square" : "circle"))
                    .foregroundStyle(selected ? Theme.accent : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.label).font(.subheadline)
                    if let detail = option.detail, !detail.isEmpty {
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func binding(custom question: String) -> Binding<String> {
        Binding(
            get: { custom[question] ?? "" },
            set: { value in
                custom[question] = value
                if !value.isEmpty { chosen[question] = [] }
            }
        )
    }

    private var answers: [String: String] {
        var result: [String: String] = [:]
        for spec in specs {
            var parts = Array(chosen[spec.question] ?? []).sorted()
            if let text = custom[spec.question], !text.trimmingCharacters(in: .whitespaces).isEmpty {
                parts.append(text)
            }
            if !parts.isEmpty { result[spec.question] = parts.joined(separator: ", ") }
        }
        return result
    }

    private var complete: Bool {
        !specs.isEmpty && specs.allSatisfy { !(answers[$0.question] ?? "").isEmpty }
    }
}

// MARK: 计划

struct PlanCard: View {
    @EnvironmentObject private var app: AppModel
    let item: Item

    @State private var mode = "auto"
    @State private var editing = false
    @State private var draft = ""
    @State private var askingFeedback = false
    @State private var feedback = ""
    @State private var answered = false

    private var plan: String { JSONValue.parse(item.toolInput)?.text("plan") ?? "" }
    private var file: String? {
        guard let path = JSONValue.parse(item.toolInput)?.text("planFilePath") else { return nil }
        return (path as NSString).lastPathComponent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "list.bullet.rectangle")
                    .foregroundStyle(Theme.accent)
                Text(Phrases.key("session:plan.title")).font(.subheadline.weight(.semibold))
                if let file {
                    Text(file).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if item.state != .approval || item.resolved {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if editing {
                TextEditor(text: $draft)
                    .font(.system(.footnote, design: .monospaced))
                    .frame(minHeight: 220)
                    .padding(6)
                    .background(Theme.code, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    MarkdownText(text: plan, style: .footnote)
                        .padding(2)
                }
                .frame(maxHeight: 320)
            }

            if item.state == .approval && !item.resolved {
                controls
            } else {
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.leading, 22)
        .onAppear {
            if let before = app.activeSession?.modeBeforePlan, !before.isEmpty { mode = before }
        }
    }

    private var status: String {
        if item.resolved {
            if item.state == .denied { return Phrases.key("session:plan.returned") }
            let name = Phrases.key("session:mode.\(item.planMode ?? "auto").name")
            return Phrases.key("session:plan.approved") + " · " + name
                + (item.planEdited ? " · " + Phrases.key("session:plan.edited") : "")
        }
        return Phrases.key("session:plan.waiting")
    }

    @ViewBuilder
    private var controls: some View {
        if editing {
            HStack(spacing: 10) {
                Button(Phrases.key("session:plan.discard")) {
                    editing = false
                }
                .buttonStyle(.bordered)
                Spacer()
                Button(Phrases.key("session:plan.startEdited")) {
                    app.reply(approval: item, allowed: true,
                              plan: ["mode": mode, "edited": draft])
                    answered = true
                }
                .buttonStyle(.borderedProminent)
                .disabled(answered || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .controlSize(.large)
        } else if askingFeedback {
            VStack(alignment: .leading, spacing: 8) {
                TextField("想让它怎么改", text: $feedback, axis: .vertical)
                    .lineLimit(2...5)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button("取消") { askingFeedback = false }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button(Phrases.key("session:plan.sendBack")) {
                        var plan: [String: Any] = [:]
                        let text = feedback.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !text.isEmpty { plan["feedback"] = text }
                        app.reply(approval: item, allowed: false, plan: plan)
                        answered = true
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(answered)
                }
                .controlSize(.large)
            }
        } else {
            Picker("执行方式", selection: $mode) {
                Text(Phrases.key("session:mode.auto.name")).tag("auto")
                Text(Phrases.key("session:mode.acceptEdits.name")).tag("acceptEdits")
                Text(Phrases.key("session:mode.default.name")).tag("default")
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                Button(Phrases.key("session:plan.keepPlanning")) {
                    askingFeedback = true
                }
                .buttonStyle(.bordered)
                Button(Phrases.key("session:plan.edit")) {
                    draft = plan
                    editing = true
                }
                .buttonStyle(.bordered)
                Spacer()
                Button(Phrases.key("session:plan.start")) {
                    app.reply(approval: item, allowed: true, plan: ["mode": mode])
                    answered = true
                }
                .buttonStyle(.borderedProminent)
                .disabled(answered)
            }
            .controlSize(.large)
        }
    }
}
