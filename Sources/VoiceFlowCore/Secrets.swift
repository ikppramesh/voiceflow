import Foundation
import Security

/// Where API keys live, outside `config.json`.
public protocol SecretStore: AnyObject {
    func read(_ account: String) -> String?
    /// Empty value deletes the item.
    func write(_ value: String, for account: String)
}

/// The login keychain, one generic-password item per key, readable only by VoiceFlow.
public final class KeychainSecretStore: SecretStore {
    public let service: String

    public init(service: String = "local.voiceflow.dictation") {
        self.service = service
    }

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    public func read(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func write(_ value: String, for account: String) {
        let q = query(account)
        guard !value.isEmpty else {
            SecItemDelete(q as CFDictionary)
            return
        }
        let data = Data(value.utf8)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        if SecItemUpdate(q as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
            var add = q
            add.merge(attributes) { $1 }
            add[kSecAttrLabel as String] = "VoiceFlow \(account)"
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}

/// For tests.
public final class MemorySecretStore: SecretStore {
    public private(set) var items: [String: String] = [:]
    public init() {}
    public func read(_ account: String) -> String? { items[account] }
    public func write(_ value: String, for account: String) { items[account] = value.isEmpty ? nil : value }
}
