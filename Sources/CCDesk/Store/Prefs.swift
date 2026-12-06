import Combine
import Foundation
import Security

#if canImport(UIKit)
import UIKit
#endif

/// 服务凭据放在钥匙串里，不放 UserDefaults。
enum Keychain {
    private static let service = "ccdesk.remote"

    static func set(_ secret: String, account: String) {
        guard let data = secret.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attributes as CFDictionary, nil)
    }

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

struct StoredSettings: Codable {
    var mode: ConnectionMode = .service
    var address: String = ""
    var fingerprint: String = ""
    var deviceName: String = ""
    var deviceID: String = UUID().uuidString
    var lastSessionID: String?
    var rememberCredential: Bool = true
    var autoConnect: Bool = true
    var appLock: Bool = false
    var speakReplies: Bool = false
    var voiceLocale: String = "zh-CN"
    /// 界面
    var showThinking: Bool = true
    var showToolInput: Bool = true
    var compactTurns: Bool = true
    var fontScale: Double = 1.0
    /// 实时同步
    var liveUpdates: Bool = true
    var notifyApprovals: Bool = true
    var notifyRuns: Bool = true
    var webPrefixHint: String = ""
    /// 浏览器访问时手工指定的 `Origin` 头；留空就用地址本身推算出来的那个。
    var originOverride: String = ""

    init() {}

    // 少字段也要能读：升级后旧 plist 里没有新键，不该把整份设置丢掉
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        func bool(_ key: CodingKeys, _ fallback: Bool) -> Bool {
            (try? box.decodeIfPresent(Bool.self, forKey: key)) ?? fallback
        }
        func text(_ key: CodingKeys, _ fallback: String) -> String {
            (try? box.decodeIfPresent(String.self, forKey: key)) ?? fallback
        }
        mode = (try? box.decodeIfPresent(ConnectionMode.self, forKey: .mode)) ?? .service
        address = text(.address, "")
        fingerprint = text(.fingerprint, "")
        deviceName = text(.deviceName, "")
        deviceID = text(.deviceID, "")
        lastSessionID = try? box.decodeIfPresent(String.self, forKey: .lastSessionID)
        rememberCredential = bool(.rememberCredential, true)
        autoConnect = bool(.autoConnect, true)
        appLock = bool(.appLock, false)
        speakReplies = bool(.speakReplies, false)
        voiceLocale = text(.voiceLocale, "zh-CN")
        showThinking = bool(.showThinking, true)
        showToolInput = bool(.showToolInput, true)
        compactTurns = bool(.compactTurns, true)
        fontScale = (try? box.decodeIfPresent(Double.self, forKey: .fontScale)) ?? 1.0
        liveUpdates = bool(.liveUpdates, true)
        notifyApprovals = bool(.notifyApprovals, true)
        notifyRuns = bool(.notifyRuns, true)
        webPrefixHint = text(.webPrefixHint, "")
        originOverride = text(.originOverride, "")
    }
}

/// 本机设置。用显式的 `objectWillChange` 而不是 `@Published`，这样持久化可以直接写在 `didSet` 里。
/// 不加 `@MainActor`：它只是存储，谁写都行，也让 `ObservableObject` 的协议要求保持 nonisolated。
final class Prefs: ObservableObject {
    let objectWillChange = ObservableObjectPublisher()

    var value: StoredSettings {
        willSet { objectWillChange.send() }
        didSet { persist() }
    }

    private static let key = "ccdesk.settings"

    init() {
        var loaded: StoredSettings
        if let data = UserDefaults.standard.data(forKey: Prefs.key),
           let decoded = try? JSONDecoder().decode(StoredSettings.self, from: data) {
            loaded = decoded
        } else {
            loaded = StoredSettings()
        }
        if loaded.deviceName.isEmpty { loaded.deviceName = DeviceName.defaultValue }
        if loaded.deviceID.isEmpty { loaded.deviceID = UUID().uuidString }
        value = loaded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: Prefs.key)
    }

    static var credential: String? {
        get { Keychain.get("credential") }
        set {
            if let newValue, !newValue.isEmpty { Keychain.set(newValue, account: "credential") }
            else { Keychain.delete("credential") }
        }
    }

    static var cookie: String? {
        get { Keychain.get("cookie") }
        set {
            if let newValue, !newValue.isEmpty { Keychain.set(newValue, account: "cookie") }
            else { Keychain.delete("cookie") }
        }
    }
}

enum DeviceName {
    static var defaultValue: String {
        #if canImport(UIKit)
        return UIDevice.current.name
        #else
        return "iPhone"
        #endif
    }
}
