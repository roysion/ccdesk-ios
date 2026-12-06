import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct Composer: View {
    @EnvironmentObject private var app: AppModel
    let sessionId: String
    @Binding var draft: String

    @FocusState private var focused: Bool
    @State private var showFilePicker = false
    @State private var showPhotoPicker = false
    @State private var photo: PhotosPickerItem?
    @State private var uploading = false

    private var session: SessionInfo? { app.session(sessionId) }
    private var running: Bool { session.map { app.isRunning($0) } ?? false }
    private var canContinue: Bool { session.map { app.canContinue($0) } ?? false }
    private var tooLong: Bool { draft.count > 16_000 }

    var body: some View {
        VStack(spacing: 6) {
            Divider()
            pills
            HStack(alignment: .bottom, spacing: 6) {
                modeMenu
                voiceButton
                attachMenu
                field
                actionButton
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            if tooLong {
                Text(Phrases.key("session:composer.tooLong", ["limit": "16000"]))
                    .font(.caption2)
                    .foregroundStyle(Theme.danger)
                    .padding(.bottom, 6)
            }
        }
        .background(.bar)
        .photosPicker(isPresented: $showPhotoPicker, selection: $photo, matching: .images)
        .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) {
                upload(data, name: url.lastPathComponent)
            }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    upload(data, name: "photo-\(Int(Date().timeIntervalSince1970)).jpg")
                }
                photo = nil
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button {
                    focused = false
                } label: {
                    Text("收起键盘").font(.footnote)
                }
            }
        }
    }

    // MARK: 状态条

    private var pills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if running {
                    Chip(text: Phrases.key("nav:activity.running"), systemImage: "waveform", tint: Theme.accent)
                }
                if let session {
                    Chip(text: Phrases.key("session:mode.\(session.permissionMode).name"), tint: Theme.accent)
                    if let model = session.model {
                        Chip(text: model, tint: .secondary)
                    }
                    if let effort = session.effort {
                        Chip(text: Phrases.key("session:effort.\(effort)"), tint: .secondary)
                    }
                }
                if let percent = app.contextPercent {
                    Chip(text: Phrases.key("session:composer.contextUsed", ["percent": String(percent)]),
                         systemImage: "circle.dashed",
                         tint: percent >= 85 ? Theme.danger : (percent >= 65 ? Theme.warn : .secondary))
                }
                ForEach(app.quota.headline, id: \.label) { row in
                    Chip(text: "\(row.label) \(row.percent)%",
                         tint: row.percent >= 90 ? Theme.danger : (row.percent >= 70 ? Theme.warn : .secondary))
                }

            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
        }
    }

    // MARK: 输入

    private var field: some View {
        TextField(Phrases.key("session:composer.placeholder"), text: $draft, axis: .vertical)
            .lineLimit(1...6)
            .focused($focused)
            .textFieldStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var attachMenu: some View {
        Menu {
            Button {
                showPhotoPicker = true
            } label: {
                Label("从相册选图片", systemImage: "photo")
            }
            Button {
                showFilePicker = true
            } label: {
                Label("从本机选文件", systemImage: "folder")
            }
        } label: {
            Group {
                if uploading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "paperclip")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 30, height: 34)
        }
        .accessibilityLabel("附件")
    }

    private var voiceButton: some View {
        Button {
            app.toggleVoice { text in
                draft = (draft.isEmpty ? "" : draft + " ") + text
            }
        } label: {
            Image(systemName: app.voiceRecording ? "mic.fill" : "mic")
                .font(.system(size: 15))
                .foregroundStyle(app.voiceRecording ? Theme.danger : .secondary)
                .frame(width: 30, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("语音输入")
    }

    private var modeMenu: some View {
        Menu {
            if let session {
                Section(Phrases.key("session:mode.label")) {
                    ForEach(["auto", "default", "acceptEdits", "plan", "bypassPermissions"], id: \.self) { mode in
                        Button {
                            app.setPermissionMode(session, mode)
                        } label: {
                            if session.permissionMode == mode {
                                Label(Phrases.key("session:mode.\(mode).name"), systemImage: "checkmark")
                            } else {
                                Text(Phrases.key("session:mode.\(mode).name"))
                            }
                        }
                    }
                }
                Section(Phrases.key("session:model.model")) {
                    Button {
                        app.setModel(session, nil)
                    } label: {
                        if session.model == nil {
                            Label(Phrases.key("session:model.default"), systemImage: "checkmark")
                        } else {
                            Text(Phrases.key("session:model.default"))
                        }
                    }
                    ForEach(app.models) { model in
                        Button {
                            app.setModel(session, model.value)
                        } label: {
                            if session.model == model.value {
                                Label(model.name, systemImage: "checkmark")
                            } else {
                                Text(model.name)
                            }
                        }
                    }
                }
                Section(Phrases.key("session:effort.label")) {
                    Button {
                        app.setEffort(session, nil)
                    } label: {
                        if session.effort == nil {
                            Label(Phrases.key("session:effort.native"), systemImage: "checkmark")
                        } else {
                            Text(Phrases.key("session:effort.native"))
                        }
                    }
                    ForEach(["low", "medium", "high", "xhigh", "max"], id: \.self) { effort in
                        Button {
                            app.setEffort(session, effort)
                        } label: {
                            if session.effort == effort {
                                Label(Phrases.key("session:effort.\(effort)"), systemImage: "checkmark")
                            } else {
                                Text(Phrases.key("session:effort.\(effort)"))
                            }
                        }
                    }
                }
                Section {
                    Button {
                        app.compact()
                    } label: {
                        Label(Phrases.key("session:composer.compact"),
                              systemImage: "rectangle.compress.vertical")
                    }
                }
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.body)
                .padding(9)
                .background(Theme.card, in: Circle())
        }
        .accessibilityLabel(Phrases.key("session:mode.label"))
    }

    @ViewBuilder
    private var actionButton: some View {
        if running {
            Button {
                app.stopRun()
            } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(11)
                    .background(Theme.danger.opacity(0.15), in: Circle())
                    .foregroundStyle(Theme.danger)
            }
            .accessibilityLabel(Phrases.key("session:composer.stop"))
        } else if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && canContinue {
            Button {
                app.continueRun()
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(11)
                    .background(Theme.accent.opacity(0.15), in: Circle())
                    .foregroundStyle(Theme.accent)
            }
            .accessibilityLabel(Phrases.key("session:composer.continue"))
        } else {
            Button {
                focused = false
                app.sendMessage(draft)
                draft = ""
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title2)
                    .foregroundStyle(canSend ? Theme.accent : Color.secondary.opacity(0.5))
            }
            .disabled(!canSend)
            .accessibilityLabel(Phrases.key("session:composer.send"))
        }
    }

    private func upload(_ data: Data, name: String) {
        guard let session = app.session(sessionId) else { return }
        uploading = true
        Task {
            if let path = await app.uploadAttachment(data, name: name, session: session) {
                app.sendMessage("（附件已上传）\(path)")
            }
            uploading = false
        }
    }

    private var canSend: Bool {
        !tooLong && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
