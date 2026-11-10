// Copyright (c) 2026 Wilder Lopez. MIT License.

#if DEBUG
import CryptoKit
import Foundation

/// DEBUG ONLY. A P-256 key store in software, with CryptoKit.
///
/// It exists for two reasons and must never ship: the tests (as the fake key store) and the
/// iOS Simulator, which has no Secure Enclave. The private key is kept in `storage` in the
/// clear, so anyone who can read that storage can sign as this device. Release builds do not
/// compile this file.
@MainActor
public final class SoftwareKeyStore: SigningKeyStore {
    private let storage: any SecretStorage
    /// Every signature made, with its use, so tests can check which prompts would appear.
    public private(set) var signatures: [(tag: String, use: KeyUse)] = []
    public private(set) var endedSessions = 0
    /// When set, `sign` waits on it: lets a test hold a signature in flight.
    public var signGate: (@MainActor () async -> Void)?
    /// When set, `sign` fails with this error (for example, a cancelled Face ID).
    public var failure: SigningKeyError?

    public init(storage: any SecretStorage = InMemorySecretStorage()) {
        self.storage = storage
    }

    public func createKey(tag: String) throws(SigningKeyError) -> Data {
        if try load(tag) != nil { throw .system("a key with this tag exists") }
        let key = P256.Signing.PrivateKey()
        do {
            try storage.set(key.rawRepresentation, forKey: Self.storageKey(tag))
        } catch {
            throw .system("storage")
        }
        return key.publicKey.x963Representation
    }

    /// Imports a known private key (32-byte scalar), for golden-vector tests.
    public func importKey(tag: String, rawPrivateKey: Data) throws {
        let key = try P256.Signing.PrivateKey(rawRepresentation: rawPrivateKey)
        try storage.set(key.rawRepresentation, forKey: Self.storageKey(tag))
    }

    public func publicKey(tag: String) throws(SigningKeyError) -> Data {
        guard let key = try load(tag) else { throw .keyNotFound }
        return key.publicKey.x963Representation
    }

    public func sign(_ message: Data, tag: String, use: KeyUse) async throws(SigningKeyError) -> Data {
        if let signGate { await signGate() }
        if let failure { throw failure }
        guard let key = try load(tag) else { throw .keyNotFound }
        signatures.append((tag, use))
        do {
            // Go through DER, like the Secure Enclave does, so the conversion is exercised.
            let der = try key.signature(for: message).derRepresentation
            return try ECDSASignature.raw(fromDER: der)
        } catch {
            throw .system("signing failed")
        }
    }

    public func deleteKey(tag: String) throws(SigningKeyError) {
        do {
            try storage.removeData(forKey: Self.storageKey(tag))
        } catch {
            throw .system("storage")
        }
    }

    public func endSession() {
        endedSessions += 1
    }

    public func hasKey(tag: String) -> Bool {
        (try? load(tag)) != nil
    }

    private func load(_ tag: String) throws(SigningKeyError) -> P256.Signing.PrivateKey? {
        let data: Data?
        do {
            data = try storage.data(forKey: Self.storageKey(tag))
        } catch {
            throw .system("storage")
        }
        guard let data else { return nil }
        guard let key = try? P256.Signing.PrivateKey(rawRepresentation: data) else { throw .system("corrupt key") }
        return key
    }

    private static func storageKey(_ tag: String) -> String { "software-key.\(tag)" }
}
#endif
