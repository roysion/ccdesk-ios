import SwiftUI

/// 终端：看会话所在电脑上的命令输出，也能把输出存成文件带走。
struct TerminalView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var command = ""
    @State private var shareURL: URL?
    @FocusState private var typing: Bool

    private var terminal: TerminalState? { app.terminal }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                output
                Divider()
                quickRow
                inputRow
            }
            .navigationTitle("终端")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Phrases.key("common:close")) {
                        app.closeTerminal()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            saveOutput()
                        } label: {
                            Label("保存输出为文件", systemImage: "square.and.arrow.down")
                        }
                        Button {
                            app.clearTerminalOutput()
                        } label: {
                            Label("清屏", systemImage: "eraser")
                        }
                        Button {
                            app.terminalResize(cols: 120, rows: 40)
                        } label: {
                            Label("加宽", systemImage: "arrow.left.and.right")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
                if let shareURL { ShareSheet(items: [shareURL]) }
            }

        }
    }

    private var output: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(displayText)
                        .font(.system(size: 10 * TextScale.factor, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                    Color.clear.frame(height: 1).id("end")
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .onChange(of: terminal?.text ?? "") { _, _ in
                proxy.scrollTo("end", anchor: .bottom)
            }
            .background(Theme.code)
        }
    }

    private var displayText: String {
        guard let terminal else { return "正在打开终端…" }
        let screen = terminal.screen.text
        if !screen.isEmpty { return screen }
        if !terminal.text.isEmpty { return terminal.text }
        if terminal.alive {
            return "已连接。这里执行的是会话所在电脑上的命令：\nls · pwd · cat 文件 · base64 -w0 文件\n\n注意：PTY 的输出只保留文本，颜色和光标位置会被去掉。"
        }
        return terminal.requested ? "终端已结束。" : "正在等待服务端打开终端…"
    }

    private var quickRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    key("⏎", "\r")
                    key("Esc", "\u{1B}")
                    key("↑", "\u{1B}[A")
                    key("↓", "\u{1B}[B")
                    key("Tab", "\t")
                    key("^C", "\u{3}")
                    key("y", "y")
                    key("n", "n")
                }
                .padding(.horizontal, 12)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    quick("ls -la")
                    quick("pwd")
                    quick("git status")
                    quick("tail -n 50")
                }
                .padding(.horizontal, 12)
            }
            Text("这里跑的是会话所在电脑上的 Claude Code 交互界面（所以会出现「信任这个文件夹」之类的选择）：方向键选、⏎ 确认、^C 中断。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 12)
        }
        .padding(.vertical, 6)
    }

    private func key(_ label: String, _ sequence: String) -> some View {
        Button {
            app.terminalSend(sequence)
        } label: {
            Text(label)
                .font(.system(.caption, design: .monospaced))
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Theme.code, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!(terminal?.alive ?? false))
    }

    private func quick(_ text: String) -> some View {
        Button {
            app.terminalInput(text)
        } label: {
            Text(text)
                .font(.system(.caption, design: .monospaced))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Theme.card, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!(terminal?.alive ?? false))
    }

    private var inputRow: some View {
        HStack(spacing: 8) {
            TextField("输入命令", text: $command)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($typing)
                .font(.system(.body, design: .monospaced))
                .textFieldStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .onSubmit { send() }
            Button {
                send()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title2)
                    .foregroundStyle((terminal?.alive ?? false) ? Theme.accent : Color.secondary)
            }
            .disabled(!(terminal?.alive ?? false))
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("收起键盘") { typing = false }.font(.footnote)
            }
        }
    }

    private func send() {
        let text = command
        command = ""
        app.terminalInput(text)
    }

    private func saveOutput() {
        guard let terminal, !terminal.text.isEmpty else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("terminal-output")
            .appendingPathExtension("txt")
        do {
            try terminal.text.write(to: url, atomically: true, encoding: .utf8)
            shareURL = url
        } catch {
            app.notice = error.localizedDescription
        }
    }
}
