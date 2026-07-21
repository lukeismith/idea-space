import Foundation
import Security

/// Secrets the app stores on the user's behalf. String-raw so a store can key on
/// the value (Keychain account, dictionary key) without a mapping table. One key
/// per external AI provider whose plan generator authenticates with the user's
/// own API key (see `ExternalProvider`).
public enum CredentialKey: String, Sendable {
    case anthropicAPIKey
    case openAIAPIKey
    case geminiAPIKey
    case grokAPIKey
}

/// The seam every credential read/write goes through, so generators and the
/// Claude account surface can be tested with an in-memory double and no Keychain.
public protocol CredentialStoring: Sendable {
    func read(_ key: CredentialKey) -> String?
    func write(_ value: String, for key: CredentialKey) throws
    func delete(_ key: CredentialKey) throws
}

/// Thrown when the Keychain returns an unexpected `OSStatus`.
public struct CredentialStoreError: Error, Sendable, Equatable {
    public let status: OSStatus
    public init(status: OSStatus) { self.status = status }
}

/// Production store: a generic-password Keychain item per key, under one service.
/// Uses only the `Security` framework so it builds and runs on both iOS and the
/// macOS `swift test` host (Core never imports UIKit).
public struct KeychainCredentialStore: CredentialStoring {
    /// Namespaced so the app's credentials never collide with other items.
    public static let service = "com.lukesmith.ideaspace.credentials"

    public init() {}

    public func read(_ key: CredentialKey) -> String? {
        var query = baseQuery(for: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        return value
    }

    public func write(_ value: String, for key: CredentialKey) throws {
        let data = Data(value.utf8)
        let query = baseQuery(for: key)

        // Update in place when the item already exists, else insert.
        let updateStatus = SecItemUpdate(
            query as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        if updateStatus == errSecSuccess { return }
        if updateStatus != errSecItemNotFound {
            throw CredentialStoreError(status: updateStatus)
        }

        var insert = query
        insert[kSecValueData as String] = data
        let addStatus = SecItemAdd(insert as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw CredentialStoreError(status: addStatus)
        }
    }

    public func delete(_ key: CredentialKey) throws {
        let status = SecItemDelete(baseQuery(for: key) as CFDictionary)
        // Deleting an absent key is success from the caller's point of view.
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CredentialStoreError(status: status)
        }
    }

    private func baseQuery(for key: CredentialKey) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: key.rawValue,
        ]
    }
}

/// Test/preview double. Lock-guarded so it is safe to hand to `Sendable` value
/// types that may touch it off the main actor.
public final class InMemoryCredentialStore: CredentialStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [CredentialKey: String] = [:]

    public init() {}

    public func read(_ key: CredentialKey) -> String? {
        lock.lock(); defer { lock.unlock() }
        return storage[key]
    }

    public func write(_ value: String, for key: CredentialKey) throws {
        lock.lock(); defer { lock.unlock() }
        storage[key] = value
    }

    public func delete(_ key: CredentialKey) throws {
        lock.lock(); defer { lock.unlock() }
        storage[key] = nil
    }
}
