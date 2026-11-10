// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation

/// Why a key is being used. It decides whether a recent authentication may be reused
/// (DEVICE-PAIRING.md section 7): reads reuse one for a few minutes, everything that changes
/// something asks for Face ID or Touch ID again.
public enum KeyUse: Sendable, Equatable {
    /// A `GET`: may reuse the session's authentication.
    case read
    /// `ban`, `unban` or `revoke`: always a fresh prompt.
    case mutation
    /// The proof of a pairing claim: a fresh prompt.
    case pairing

    public var requiresFreshAuthentication: Bool { self != .read }
}

public enum SigningKeyError: Error, Equatable, Sendable {
    /// No key with that tag (deleted, or never created on this device).
    case keyNotFound
    /// The key exists but can never be used again: Face ID or Touch ID was re-enrolled, and a
    /// `.biometryCurrentSet` key dies with the old enrollment. The Worker must be paired again.
    case keyInvalidated
    /// The user cancelled Face ID / Touch ID, or it failed.
    case authenticationFailed
    /// No Secure Enclave on this device (for example an Intel Mac without T2, or the Simulator
    /// in a release build).
    case unavailable
    /// Any other Security framework error.
    case system(String)
}

/// Keeps one P-256 key per paired Worker. The private key never leaves the store.
@MainActor
public protocol SigningKeyStore: AnyObject {
    /// Creates a new key and returns its public key as the 65-byte uncompressed point
    /// (`0x04 || X || Y`). Fails if a key with that tag exists.
    func createKey(tag: String) throws(SigningKeyError) -> Data
    /// The 65-byte public key of an existing key.
    func publicKey(tag: String) throws(SigningKeyError) -> Data
    /// ECDSA P-256 with SHA-256 over `message`, as raw `r || s` (64 bytes).
    func sign(_ message: Data, tag: String, use: KeyUse) async throws(SigningKeyError) -> Data
    /// Removes the key. Not an error if it does not exist.
    func deleteKey(tag: String) throws(SigningKeyError)
    /// Forgets the reusable authentication, so the next read asks again (for example when the
    /// app goes to the background).
    func endSession()
}

/// The localized reasons shown in the Face ID / Touch ID prompt.
public struct AuthenticationPrompts: Sendable {
    public var read: String
    public var mutation: String
    public var pairing: String

    public init(read: String, mutation: String, pairing: String) {
        self.read = read
        self.mutation = mutation
        self.pairing = pairing
    }

    func reason(for use: KeyUse) -> String {
        switch use {
        case .read: read
        case .mutation: mutation
        case .pairing: pairing
        }
    }
}

extension SigningKeyError {
    /// The key is gone for good: only pairing again helps.
    public var isKeyLost: Bool { self == .keyNotFound || self == .keyInvalidated }
}

/// When a read may reuse the last authentication: within `maxAge` (5 minutes by default) of it.
public struct AuthenticationSessionPolicy: Sendable {
    public var maxAge: TimeInterval

    public init(maxAge: TimeInterval = 300) {
        self.maxAge = maxAge
    }

    public func mayReuse(authenticatedAt: Date?, now: Date, use: KeyUse) -> Bool {
        guard !use.requiresFreshAuthentication, let authenticatedAt else { return false }
        let age = now.timeIntervalSince(authenticatedAt)
        return age >= 0 && age < maxAge
    }
}
