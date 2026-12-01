import Foundation
import Security

public struct SyncCredentials: Codable, Equatable, Sendable {
    public let serverUrl: String
    public let token: String
    public let key: String
    public let graphId: String

    public init(serverUrl: String, token: String, key: String, graphId: String) {
        self.serverUrl = serverUrl
        self.token = token
        self.key = key
        self.graphId = graphId
    }
}

public protocol SyncCredentialStore: Sendable {
    func load(for account: String) -> SyncCredentials?
    func save(_ credentials: SyncCredentials, for account: String) throws
    func delete(for account: String)
}

public enum SyncKeychainError: Error, LocalizedError {
    case unexpectedStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case let .unexpectedStatus(status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return message
            }
            return "Keychain error \(status)"
        }
    }
}

public final class KeychainCredentialStore: SyncCredentialStore, @unchecked Sendable {
    private let service: String

    public init(service: String = "app.pith.sync") {
        self.service = service
    }

    public func load(for account: String) -> SyncCredentials? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(SyncCredentials.self, from: data)
    }

    public func save(_ credentials: SyncCredentials, for account: String) throws {
        let data = try JSONEncoder().encode(credentials)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus != errSecSuccess {
                throw SyncKeychainError.unexpectedStatus(addStatus)
            }
        } else if updateStatus != errSecSuccess {
            throw SyncKeychainError.unexpectedStatus(updateStatus)
        }
    }

    public func delete(for account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

public final class InMemoryCredentialStore: SyncCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: SyncCredentials] = [:]

    public init() {}

    public func load(for account: String) -> SyncCredentials? {
        lock.lock()
        defer { lock.unlock() }
        return storage[account]
    }

    public func save(_ credentials: SyncCredentials, for account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        storage[account] = credentials
    }

    public func delete(for account: String) {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: account)
    }
}
