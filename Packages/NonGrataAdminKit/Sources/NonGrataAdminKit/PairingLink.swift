// Copyright (c) 2026 Wilder Lopez. MIT License.

import CryptoKit
import Foundation

/// `nongrata://pair?v=1&url=…&id=…&secret=…&role=…`, the link inside the pairing QR code
/// (DEVICE-PAIRING.md section 2.1). Parsing is strict: anything unexpected in a field the app
/// relies on is an error, because the link decides which server the device trusts.
///
/// The secret is never printed: `description` redacts it.
public struct PairingLink: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The Worker's origin: `https://host[:port]`, no path, no query.
    public let workerURL: URL
    /// The host to show the user before claiming (lowercase, with the port if not 443).
    public let host: String
    /// The pairing `id` (16 bytes, base64url).
    public let pairingID: String
    /// The pairing `secret` (32 bytes, base64url). Forget it after the claim.
    public let secret: String
    /// The role the admin chose. The Worker's answer to the claim is authoritative.
    public let role: DeviceRole

    public static let maxLength = 2048

    public enum Failure: Error, Equatable, Sendable {
        case tooLong
        case notAPairingLink
        case unsupportedVersion
        case missingField(String)
        case duplicateField(String)
        case invalidWorkerURL
        case invalidID
        case invalidSecret
        case invalidRole
    }

    public init(parsing input: String) throws(Failure) {
        let string = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard string.utf8.count <= Self.maxLength else { throw .tooLong }
        guard let components = URLComponents(string: string),
              components.scheme?.lowercased() == "nongrata",
              components.percentEncodedHost?.lowercased() == "pair",
              components.port == nil, components.user == nil, components.password == nil,
              components.percentEncodedPath.isEmpty || components.percentEncodedPath == "/",
              components.fragment == nil,
              let query = components.percentEncodedQuery else {
            throw .notAPairingLink
        }

        var fields: [String: String] = [:]
        let known: Set<String> = ["v", "url", "id", "secret", "role"]
        for pair in query.split(separator: "&", omittingEmptySubsequences: true) {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let name = String(bytes: QueryEncoding.percentDecode(parts[0], plusAsSpace: true), encoding: .utf8) else { throw .notAPairingLink }
            // Unknown fields are ignored, so a later version can add one (e.g. `expires_at`).
            guard known.contains(name) else { continue }
            guard fields[name] == nil else { throw .duplicateField(name) }
            let raw = parts.count > 1 ? parts[1] : ""
            guard let value = String(bytes: QueryEncoding.percentDecode(raw, plusAsSpace: true), encoding: .utf8) else { throw .notAPairingLink }
            fields[name] = value
        }

        func field(_ name: String) throws(Failure) -> String {
            guard let value = fields[name], !value.isEmpty else { throw .missingField(name) }
            return value
        }

        guard try field("v") == "1" else { throw .unsupportedVersion }
        let (origin, host) = try Self.workerOrigin(try field("url"))
        let id = try field("id")
        guard Base64URL.decode(id)?.count == 16 else { throw .invalidID }
        let secret = try field("secret")
        guard Base64URL.decode(secret)?.count == 32 else { throw .invalidSecret }
        guard let role = DeviceRole(rawValue: try field("role")) else { throw .invalidRole }

        workerURL = origin
        self.host = host
        pairingID = id
        self.secret = secret
        self.role = role
    }

    /// `https` only, a host, an optional port, and nothing else (no user, path, query or
    /// fragment). A path of `/` is tolerated.
    static func workerOrigin(_ string: String) throws(Failure) -> (URL, String) {
        guard let c = URLComponents(string: string),
              c.scheme?.lowercased() == "https",
              let rawHost = c.percentEncodedHost, !rawHost.isEmpty,
              c.user == nil, c.password == nil,
              c.percentEncodedPath.isEmpty || c.percentEncodedPath == "/",
              c.percentEncodedQuery == nil, c.fragment == nil,
              rawHost.utf8.allSatisfy(isHostByte) else {
            throw .invalidWorkerURL
        }
        let host = rawHost.lowercased()
        let hostWithPort: String
        if let port = c.port, port != 443 {
            guard (1...65535).contains(port) else { throw .invalidWorkerURL }
            hostWithPort = "\(host):\(port)"
        } else {
            hostWithPort = host
        }
        guard let url = URL(string: "https://\(hostWithPort)") else { throw .invalidWorkerURL }
        return (url, hostWithPort)
    }

    /// Letters, digits, `-`, `.`, and `[ ] :` for IPv6 literals. No percent-encoded hosts.
    private static func isHostByte(_ b: UInt8) -> Bool {
        switch b {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"),
             UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "["), UInt8(ascii: "]"), UInt8(ascii: ":"):
            true
        default:
            false
        }
    }

    public var description: String {
        "PairingLink(host: \(host), id: \(pairingID), role: \(role.rawValue), secret: <redacted>)"
    }

    public var debugDescription: String { description }
}

/// The two derived values of DEVICE-PAIRING.md sections 2.2 and 2.3.
public enum PairingCrypto {
    /// What the claim's `proof` signs: `"NONGRATA-PAIR-V1\n" + id + "\n" + public_key`, where
    /// `id` and `public_key` are the base64url strings exactly as sent in the claim.
    public static func proofMessage(pairingID: String, publicKey: String) -> Data {
        Data("NONGRATA-PAIR-V1\n\(pairingID)\n\(publicKey)".utf8)
    }

    /// The first 4 bytes of `SHA-256("NONGRATA-VERIFY-V1\n" + id + "\n" + public_key)` as a
    /// big-endian unsigned integer, modulo 1 000 000, padded to 6 digits.
    public static func verificationCode(pairingID: String, publicKey: String) -> String {
        let digest = Array(SHA256.hash(data: Data("NONGRATA-VERIFY-V1\n\(pairingID)\n\(publicKey)".utf8)))
        let value = UInt32(digest[0]) << 24 | UInt32(digest[1]) << 16 | UInt32(digest[2]) << 8 | UInt32(digest[3])
        let code = String(value % 1_000_000)
        return String(repeating: "0", count: 6 - code.count) + code
    }

    /// `123456` as `123 456`, the way the CLI shows it.
    public static func formatted(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return "\(code.prefix(3)) \(code.suffix(3))"
    }
}
