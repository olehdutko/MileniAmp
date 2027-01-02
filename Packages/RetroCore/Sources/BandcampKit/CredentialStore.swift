import Foundation
import Security

public protocol BandcampCredentialStore: Sendable {
    func load() -> SubsonicCredentials?
    func save(_ credentials: SubsonicCredentials) throws
    func delete()
}

/// Keeps the Subsonic login in the user's Keychain; it is never written to session JSON or logs.
public struct KeychainCredentialStore: BandcampCredentialStore {
    private let service: String

    public init(service: String = "org.mileniamp.bandcamp") {
        self.service = service
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "subsonic"]
    }

    public func load() -> SubsonicCredentials? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(SubsonicCredentials.self, from: data)
    }

    public func save(_ credentials: SubsonicCredentials) throws {
        let data = try JSONEncoder().encode(credentials)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(added)) }
    }

    public func delete() {
        SecItemDelete(query as CFDictionary)
    }
}
