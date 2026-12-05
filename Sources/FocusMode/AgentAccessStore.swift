import Combine
import Foundation
import Security

@MainActor
final class AgentAccessStore: ObservableObject {
    @Published private(set) var isEnabled: Bool
    @Published private(set) var errorMessage: String?
    @Published private(set) var tokenGeneration = UUID()

    private let defaults = UserDefaults.standard
    private let enabledKey = "agentControlEnabled"
    private let keychainService = "com.psycho.app.agent-control"
    private let keychainAccount = "connector-access-token"

    init() {
        isEnabled = false
        errorMessage = nil
        let wasEnabled = defaults.bool(forKey: enabledKey)
        if wasEnabled, readToken() == nil {
            isEnabled = false
            errorMessage = "Agent control was disabled because its local access token is unavailable."
            defaults.set(false, forKey: enabledKey)
        } else {
            isEnabled = wasEnabled
        }
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled else {
            disableAndRevokeAccess()
            return
        }

        errorMessage = nil

        if readToken() == nil, storeToken(makeToken()) == nil {
            isEnabled = false
            defaults.set(false, forKey: enabledKey)
            errorMessage = "Psycho could not create a secure local access token."
            return
        }

        isEnabled = true
        defaults.set(true, forKey: enabledKey)
    }

    func revealToken() -> String? {
        guard isEnabled else { return nil }
        return readToken()
    }

    func regenerateToken() -> String? {
        guard isEnabled else { return nil }
        let token = makeToken()
        guard storeToken(token) != nil else {
            errorMessage = "Psycho could not replace the secure local access token."
            return nil
        }
        tokenGeneration = UUID()
        errorMessage = nil
        return token
    }

    func disableAndRevokeAccess() {
        deleteToken()
        isEnabled = false
        errorMessage = nil
        tokenGeneration = UUID()
        defaults.set(false, forKey: enabledKey)
    }

    func connectorToken() -> String? {
        guard isEnabled else { return nil }
        return readToken()
    }

    private func makeToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let count = bytes.count
        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else {
            return "\(UUID().uuidString)\(UUID().uuidString)".replacingOccurrences(of: "-", with: "")
        }
        return Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func readToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty
        else { return nil }
        return token
    }

    @discardableResult
    private func storeToken(_ token: String) -> String? {
        let data = Data(token.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updateStatus == errSecSuccess {
            return token
        }
        guard updateStatus == errSecItemNotFound else { return nil }

        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else { return nil }
        return token
    }

    private func deleteToken() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        SecItemDelete(query as CFDictionary)
    }
}
