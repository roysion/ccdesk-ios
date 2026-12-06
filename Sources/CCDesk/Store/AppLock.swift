import Foundation
import LocalAuthentication
import SwiftUI

/// 进 App 时的 Face ID / 指纹锁。
@MainActor
final class AppLock: ObservableObject {
    @Published private(set) var locked = false
    @Published var error: String?
    private var wanted = false

    func configure(_ enabled: Bool) {
        wanted = enabled
        locked = enabled
    }

    var available: Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    func unlock() {
        guard locked else { return }
        let context = LAContext()
        context.localizedFallbackTitle = "用密码"
        error = nil
        Task {
            do {
                let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                          localizedReason: "解锁 CC Desk")
                if ok { locked = false }
                else { error = "没有通过验证。" }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func lockIfNeeded() {
        if wanted { locked = true }
    }
}
