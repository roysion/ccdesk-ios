import Foundation
import LocalAuthentication
import SwiftUI

/// 进 App 时的 Face ID / 指纹锁。
@MainActor
final class AppLock: ObservableObject {
    @Published private(set) var locked = false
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
        Task {
            let ok = (try? await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                        localizedReason: "解锁 CC Desk")) ?? false
            if ok { locked = false }
        }
    }

    func lockIfNeeded() {
        if wanted { locked = true }
    }
}
