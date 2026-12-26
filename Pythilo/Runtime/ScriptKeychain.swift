import Foundation
import Security

/// Scope the service to the directory's identity and creation time. A new
/// project with the same name or an imported copy does not inherit credentials.
struct ScriptKeychain: Sendable {
    let namespace: String

    init(root: String) throws {
        namespace = "com.sergiiziborov.Pythilo.script." + (try Project(url: URL(filePath: root)).automationID())
    }

    func perform(_ op: String, service: String, account: String, password: String?) throws -> String? {
        // Encoding the pair separately from the service namespace keeps every
        // query exact, including delete. Never accept a query from Python.
        let key = try JSONEncoder().encode([service, account]).base64EncodedString()
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: namespace,
            kSecAttrAccount as String: key,
            kSecAttrSynchronizable as String: false
        ]
        let status: OSStatus
        switch op {
        case "keychain.get":
            query[kSecReturnData as String] = true
            var value: CFTypeRef?
            status = SecItemCopyMatching(query as CFDictionary, &value)
            if status == errSecItemNotFound { return nil }
            if status == errSecSuccess, let data = value as? Data { return String(decoding: data, as: UTF8.self) }
        case "keychain.set":
            guard let password else { throw ScriptBridgeError("Supply a password.") }
            let update = [kSecValueData as String: Data(password.utf8)]
            let changed = SecItemUpdate(query as CFDictionary, update as CFDictionary)
            if changed == errSecItemNotFound {
                query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                query[kSecValueData as String] = Data(password.utf8)
                status = SecItemAdd(query as CFDictionary, nil)
            } else {
                status = changed
            }
        case "keychain.delete":
            status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound { return nil }
        default:
            throw ScriptBridgeError("Unknown script Keychain operation.")
        }
        guard status == errSecSuccess else { throw ScriptBridgeError("Keychain operation failed (\(status)).") }
        return nil
    }
}
