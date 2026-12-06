import AppIntents
import Foundation

/// Siri / 快捷指令进来的一句话，等界面起来后发出去。
@MainActor
enum PendingIntentText {
    static var value: String?
}

struct SendTaskIntent: AppIntent {
    static var title: LocalizedStringResource = "给 CC Desk 下任务"
    static var description = IntentDescription("把一句话发进你最近用的会话")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "内容")
    var text: String

    init() {}

    init(text: String) {
        self.text = text
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        await MainActor.run { PendingIntentText.value = text }
        return .result(dialog: "好，已经放进输入框")
    }
}

struct CCDeskShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SendTaskIntent(),
            phrases: [
                "用 \(.applicationName) 下任务",
                "让 \(.applicationName) 干活",
            ],
            shortTitle: "下任务",
            systemImageName: "paperplane"
        )
    }
}
