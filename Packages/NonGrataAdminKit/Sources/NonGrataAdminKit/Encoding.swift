// Copyright (c) 2026 Wilder Lopez. MIT License.

import CryptoKit
import Foundation

/// Base64url without padding (RFC 4648 section 5), the encoding of every binary field in the
/// pairing protocol: ids, secrets, nonces, public keys and signatures.
public enum Base64URL {
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Strict decoding: only `A-Z a-z 0-9 - _`, no padding, no whitespace, and the canonical
    /// form (unused trailing bits must be zero, so every value has exactly one encoding).
    public static func decode(_ string: String) -> Data? {
        guard string.utf8.allSatisfy(isAlphabet), string.utf8.count % 4 != 1 else { return nil }
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.utf8.count % 4) % 4)
        guard let data = Data(base64Encoded: base64), encode(data) == string else { return nil }
        return data
    }

    private static func isAlphabet(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"):
            true
        default:
            false
        }
    }
}

enum Hex {
    static func encode<D: Sequence>(_ bytes: D) -> String where D.Element == UInt8 {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}

enum Digest {
    /// Lowercase hex SHA-256.
    static func sha256Hex(_ data: Data) -> String {
        Hex.encode(SHA256.hash(data: data))
    }
}
