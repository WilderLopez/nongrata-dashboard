// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation

/// Adds a credential to a request. Exactly one identity per request: an authenticator never
/// leaves both `Authorization` and `NonGrata-Device` on it.
@MainActor
public protocol RequestAuthenticator: AnyObject {
    func authenticate(_ request: HTTPRequest, use: KeyUse) async throws -> HTTPRequest
}

/// The header names of DEVICE-PAIRING.md section 3.1.
public enum SignatureHeader {
    public static let device = "NonGrata-Device"
    public static let timestamp = "NonGrata-Timestamp"
    public static let nonce = "NonGrata-Nonce"
    public static let signature = "NonGrata-Signature"
}

/// Signs every request with the device's key (DEVICE-PAIRING.md section 3).
@MainActor
public final class DeviceSignatureAuthenticator: RequestAuthenticator {
    public let deviceID: String
    private let keyTag: String
    private let keyStore: any SigningKeyStore
    private let now: () -> Date
    private let randomBytes: (Int) -> Data
    /// Called once the key turns out to be gone for good (`SigningKeyError.isKeyLost`), so the
    /// app can mark the Worker "needs pairing again". The error is still thrown.
    private let onKeyLost: (@MainActor (SigningKeyError) -> Void)?

    public init(
        deviceID: String,
        keyTag: String,
        keyStore: any SigningKeyStore,
        now: @escaping () -> Date = Date.init,
        randomBytes: @escaping (Int) -> Data = SecureRandom.bytes,
        onKeyLost: (@MainActor (SigningKeyError) -> Void)? = nil
    ) {
        self.deviceID = deviceID
        self.keyTag = keyTag
        self.keyStore = keyStore
        self.now = now
        self.randomBytes = randomBytes
        self.onKeyLost = onKeyLost
    }

    public func authenticate(_ request: HTTPRequest, use: KeyUse) async throws -> HTTPRequest {
        let timestamp = now().milliseconds
        let nonce = Base64URL.encode(randomBytes(16))
        let canonical = try CanonicalRequest.string(
            method: request.method, url: request.url, timestamp: timestamp,
            nonce: nonce, deviceID: deviceID, body: request.body
        )
        let signature: Data
        do {
            signature = try await keyStore.sign(Data(canonical.utf8), tag: keyTag, use: use)
        } catch {
            if error.isKeyLost { onKeyLost?(error) }
            throw error
        }
        guard signature.count == ECDSASignature.rawLength else { throw SigningKeyError.system("signature is not 64 bytes") }

        var signed = request
        signed.headers = signed.headers.filter { $0.key.caseInsensitiveCompare("Authorization") != .orderedSame }
        signed.headers[SignatureHeader.device] = deviceID
        signed.headers[SignatureHeader.timestamp] = String(timestamp)
        signed.headers[SignatureHeader.nonce] = nonce
        signed.headers[SignatureHeader.signature] = Base64URL.encode(signature)
        return signed
    }
}

#if DEBUG
/// DEBUG ONLY. `Authorization: Bearer <ADMIN_TOKEN>`, to try the app against a Worker that
/// does not support pairing yet. The token can do everything in that Worker, so it never ships:
/// release builds do not compile this class.
@MainActor
public final class BearerTokenAuthenticator: RequestAuthenticator {
    private let token: String

    public init(token: String) {
        self.token = token
    }

    public func authenticate(_ request: HTTPRequest, use: KeyUse) async throws -> HTTPRequest {
        var authenticated = request
        authenticated.headers = authenticated.headers.filter { !$0.key.lowercased().hasPrefix("nongrata-") }
        authenticated.headers["Authorization"] = "Bearer \(token)"
        return authenticated
    }
}
#endif

/// No credential at all: the pairing claim and demo mode.
@MainActor
public final class NoAuthenticator: RequestAuthenticator {
    public init() {}

    public func authenticate(_ request: HTTPRequest, use: KeyUse) async throws -> HTTPRequest { request }
}

public enum SecureRandom {
    /// Cryptographically secure random bytes (`SystemRandomNumberGenerator` is on Apple platforms).
    public static func bytes(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }
}
