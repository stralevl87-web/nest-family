import Foundation
import Security
import NestCore

enum SessionVaultError: Error { case keychain(OSStatus), invalidSession }

/// Private to the iPhone app; not shared with WidgetKit or watchOS.
struct SessionVault {
    private let service: String
    init(service: String = "com.stralevl87.nest.auth.v1") { self.service = service }
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "session"]
    }
    func load() throws -> NestStoredSession? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw SessionVaultError.keychain(status) }
        guard let data = item as? Data else { throw SessionVaultError.invalidSession }
        let stored = try JSONDecoder().decode(NestStoredSession.self, from: data)
        guard stored.session.valid else { throw SessionVaultError.invalidSession }
        return stored
    }
    func save(_ stored: NestStoredSession) throws {
        guard stored.session.valid else { throw SessionVaultError.invalidSession }
        let data = try JSONEncoder().encode(stored)
        #if os(iOS)
        let attributes: [String: Any] = [kSecValueData as String: data,
                                         kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        #else
        let attributes: [String: Any] = [kSecValueData as String: data]
        #endif
        let updated = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw SessionVaultError.keychain(updated) }
        let added = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
        guard added == errSecSuccess else { throw SessionVaultError.keychain(added) }
    }
    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SessionVaultError.keychain(status)
        }
    }
}
