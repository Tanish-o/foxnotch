import Foundation
import Observation
import Security

/// User-supplied API keys, kept in the login Keychain (never in
/// UserDefaults, logs or files). Each key is a generic password item under
/// one FOXNOTCH service name, with the provider as the account.
///
/// Views and modules read `isSet` (cached, observable) and call `value(for:)`
/// only right before a request.
@MainActor
@Observable
final class SecretStore {
    static let shared = SecretStore()

    /// Accounts that have a stored key. Bumped on every change, so modules
    /// can observe it and refresh.
    private(set) var configured: Set<String> = []

    @ObservationIgnored private let service = "\(AppIdentity.bundleID).api-keys"

    private init() {}

    /// Reads which of the given accounts have keys (one Keychain lookup each).
    func load(accounts: [String]) {
        var found: Set<String> = []
        for account in accounts where read(account) != nil {
            found.insert(account)
        }
        configured = found
    }

    func isSet(_ account: String) -> Bool {
        configured.contains(account)
    }

    func value(for account: String) -> String? {
        read(account)
    }

    /// Saves (or with an empty value, deletes) a key.
    @discardableResult
    func set(_ value: String, for account: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        delete(account)
        guard !trimmed.isEmpty else {
            configured.remove(account)
            return true
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "FOXNOTCH API key (\(account))",
            kSecValueData as String: Data(trimmed.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecSuccess {
            configured.insert(account)
            return true
        }
        Log.app.error("Keychain: saving a key failed (\(status, privacy: .public))")
        return false
    }

    private func read(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let text = String(data: data, encoding: .utf8), !text.isEmpty else { return nil }
        return text
    }

    private func delete(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
