import SwiftUI
import UIKit

@main
struct CCDeskApp: App {
    @StateObject private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .tint(Theme.accent)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        Group {
            if app.lock.locked {
                LockOverlay()
            } else if app.everReady {
                DeviceShell()
            } else {
                LoginView()
            }
        }
        .alert("出错了", isPresented: Binding(
            get: { app.notice != nil },
            set: { if !$0 { app.notice = nil } }
        )) {
            Button("好") { app.notice = nil }
        } message: {
            Text(app.notice ?? "")
        }
        .confirmationDialog("确认服务器证书", isPresented: Binding(
            get: { app.trustPrompt != nil },
            set: { if !$0 { app.trustPrompt = nil } }
        ), titleVisibility: .visible) {
            Button("信任并记住") { app.trustObservedCertificate() }
            Button("取消", role: .cancel) { app.trustPrompt = nil }
        } message: {
            Text("这台服务器的证书没有通过系统校验（自签部署常见）。核对下面这串指纹与你安装服务端时看到的一致，再决定是否信任：\n\n\(NetDelegate.pretty(app.trustPrompt?.fingerprint ?? ""))")
        }
    }
}

/// 连上之后的主体：手机上一屏是会话列表，点进去是对话。
struct DeviceShell: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var path: [String] = []
    @State private var showSettings = false
    @State private var showNewSession = false
    @State private var selected: String?

    var body: some View {
        content
    }

    @ViewBuilder
    private var content: some View {
        if sizeClass == .regular {
            NavigationSplitView {
                SessionListView(
                    onOpen: { id in
                        app.open(sessionId: id)
                        selected = id
                    },
                    onNewSession: { showNewSession = true },
                    onSettings: { showSettings = true }
                )
                .navigationTitle("会话")
            } detail: {
                if let id = selected ?? app.selectedSessionId {
                    ConversationView(sessionId: id)
                } else {
                    EmptyHint(title: "选一个会话", detail: "左边挑一条，或新建一个",
                              systemImage: "sidebar.left")
                }
            }
            .sheet(isPresented: $showSettings) { NavigationStack { SettingsView() } }
            .sheet(isPresented: $showNewSession) {
                NavigationStack { NewSessionView { id in
                    showNewSession = false
                    if let id { app.open(sessionId: id); selected = id }
                } }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if !app.phase.isReady { ConnectionBanner() }
            }
        } else {
            compactBody
        }
    }

    private var compactBody: some View {
        NavigationStack(path: $path) {
            SessionListView(
                onOpen: { id in
                    app.open(sessionId: id)
                    path = [id]
                },
                onNewSession: { showNewSession = true },
                onSettings: { showSettings = true }
            )
            .navigationDestination(for: String.self) { id in
                ConversationView(sessionId: id)
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack { SettingsView() }
        }
        .sheet(isPresented: $showNewSession) {
            NavigationStack { NewSessionView { id in
                showNewSession = false
                if let id {
                    app.open(sessionId: id)
                    path = [id]
                }
            } }
        }
        .onChange(of: app.phase) { _, phase in
            if phase == .idle {
                path = []
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // 回到前台时，通道多半已经被系统收走了
            if phase == .background {
                app.lock.lockIfNeeded()
                return
            }
            guard phase == .active else { return }
            if case .failed = app.phase {
                Task {
                    await app.connect(
                        mode: app.prefs.value.mode,
                        address: app.prefs.value.address,
                        credential: Prefs.credential ?? "",
                        totp: ""
                    )
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if !app.phase.isReady {
                ConnectionBanner()
            }
        }
    }
}

struct ConnectionBanner: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(statusText)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            Button("重试") {
                Task {
                    await app.connect(
                        mode: app.prefs.value.mode,
                        address: app.prefs.value.address,
                        credential: Prefs.credential ?? "",
                        totp: ""
                    )
                }
            }
            .font(.footnote)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.thinMaterial)
    }

    private var statusText: String {
        switch app.phase {
        case .connecting(let text): return text
        case .failed(let text): return text
        default: return "已连接"
        }
    }
}

enum Theme {
    static let accent = Color(red: 0.24, green: 0.45, blue: 0.94)
    static let card = Color(uiColor: .secondarySystemBackground)
    static let code = Color(uiColor: .tertiarySystemBackground)
    static let warn = Color.orange
    static let danger = Color.red
}
