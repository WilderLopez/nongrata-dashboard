// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation
import Security

public enum SecretStorageError: Error, Equatable, Sendable {
    /// The Keychain answered with this `OSStatus` (for example before first unlock).
    case keychain(OSStatus)
    /// Stored data that cannot be decoded.
    case corrupt
}

/// Small secrets by key: the list of paired Workers, and in DEBUG builds an admin token.
@MainActor
public protocol SecretStorage: AnyObject {
    /// `nil` if there is nothing under `key`.
    func data(forKey key: String) throws(SecretStorageError) -> Data?
    func set(_ data: Data, forKey key: String) throws(SecretStorageError)
    /// Not an error if there is nothing under `key`.
    func removeData(forKey key: String) throws(SecretStorageError)
}

/// Generic-password Keychain items of one service, readable only when unlocked and never
/// synced or restored to another device (the keys they point to cannot move either).
@MainActor
public final class KeychainSecretStorage: SecretStorage {
    private let service: String

    public init(service: String) {
        self.service = service
    }

    public func data(forKey key: String) throws(SecretStorageError) -> Data? {
        var query = baseQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess: return item as? Data
        case errSecItemNotFound: return nil
        default: throw .keychain(status)
        }
    }

    public func set(_ data: Data, forKey key: String) throws(SecretStorageError) {
        let update = SecItemUpdate(baseQuery(key) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw .keychain(update) }
        var add = baseQuery(key)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw .keychain(status) }
    }

    public func removeData(forKey key: String) throws(SecretStorageError) {
        let status = SecItemDelete(baseQuery(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw .keychain(status) }
    }

    private func baseQuery(_ key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }
}

/// For tests, previews and demo mode.
@MainActor
public final class InMemorySecretStorage: SecretStorage {
    public private(set) var values: [String: Data] = [:]

    public init() {}

    public func data(forKey key: String) throws(SecretStorageError) -> Data? { values[key] }
    public func set(_ data: Data, forKey key: String) throws(SecretStorageError) { values[key] = data }
    public func removeData(forKey key: String) throws(SecretStorageError) { values[key] = nil }
}
