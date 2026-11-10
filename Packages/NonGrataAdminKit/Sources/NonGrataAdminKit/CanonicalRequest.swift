// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation

/// The string a device signs (DEVICE-PAIRING.md section 3.2): nine lines joined with `\n`, no
/// trailing newline, UTF-8.
///
/// ```text
/// NONGRATA-SIG-V1
/// <METHOD>
/// <host, lowercase, with port if not default>
/// <path, as sent, percent-encoded>
/// <canonical query>
/// <timestamp ms>
/// <nonce>
/// <device_id>
/// <hex SHA-256 of the body, or of the empty string>
/// ```
public enum CanonicalRequest {
    public static let version = "NONGRATA-SIG-V1"

    public enum Failure: Error, Equatable {
        case noHost
    }

    public static func string(
        method: HTTPRequest.Method,
        url: URL,
        timestamp: Int64,
        nonce: String,
        deviceID: String,
        body: Data?
    ) throws(Failure) -> String {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = canonicalHost(components) else { throw .noHost }
        return [
            version,
            method.rawValue.uppercased(),
            host,
            canonicalPath(components),
            canonicalQuery(components.percentEncodedQuery),
            String(timestamp),
            nonce,
            deviceID,
            Digest.sha256Hex(body ?? Data()),
        ].joined(separator: "\n")
    }

    /// Lowercase host, plus `:port` unless it is the scheme's default. That is what a Worker sees
    /// in `new URL(request.url).host`, which drops default ports.
    static func canonicalHost(_ components: URLComponents) -> String? {
        guard let host = components.percentEncodedHost?.lowercased(), !host.isEmpty else { return nil }
        let scheme = components.scheme?.lowercased()
        guard let port = components.port else { return host }
        let isDefault = (scheme == "https" && port == 443) || (scheme == "http" && port == 80)
        return isDefault ? host : "\(host):\(port)"
    }

    /// The path as it goes on the wire; `/` when empty, as HTTP sends it.
    static func canonicalPath(_ components: URLComponents) -> String {
        let path = components.percentEncodedPath
        return path.isEmpty ? "/" : path
    }

    /// Every `name=value` pair, percent-decoded and re-encoded with only RFC 3986 unreserved
    /// characters left as they are, sorted by name and then by value, joined with `&`.
    ///
    /// Choices the draft leaves open, made here so both sides can match:
    /// - A bare `+` is a space, as `URLSearchParams` (and so the Worker) reads it; a literal plus
    ///   is `%2B`. The client never sends a bare `+`: `QueryEncoding` writes it as `%2B`.
    /// - A pair without `=` is a name with an empty value (`flag` becomes `flag=`); empty pairs
    ///   (`a=1&&b=2`) are skipped, like `URLSearchParams`.
    /// - Sorting compares the re-encoded strings byte by byte (they are ASCII).
    /// - An invalid `%` escape is kept literally, so `%zz` becomes `%25zz`.
    public static func canonicalQuery(_ percentEncodedQuery: String?) -> String {
        guard let query = percentEncodedQuery, !query.isEmpty else { return "" }
        let pairs: [(String, String)] = query.split(separator: "&", omittingEmptySubsequences: true).map { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = QueryEncoding.encode(QueryEncoding.percentDecode(parts[0], plusAsSpace: true))
            let value = parts.count > 1 ? QueryEncoding.encode(QueryEncoding.percentDecode(parts[1], plusAsSpace: true)) : ""
            return (name, value)
        }
        return pairs
            .sorted { a, b in
                a.0 == b.0 ? Array(a.1.utf8).lexicographicallyPrecedes(b.1.utf8)
                           : Array(a.0.utf8).lexicographicallyPrecedes(b.0.utf8)
            }
            .map { "\($0.0)=\($0.1)" }
            .joined(separator: "&")
    }
}

/// RFC 3986 percent-encoding with only unreserved characters (`A-Z a-z 0-9 - . _ ~`) left as
/// they are. Used both to build query strings and to canonicalize them.
public enum QueryEncoding {
    public static func encode(_ string: String) -> String {
        encode(Array(string.utf8))
    }

    static func encode(_ bytes: [UInt8]) -> String {
        var out = ""
        out.reserveCapacity(bytes.count)
        for byte in bytes {
            if isUnreserved(byte) {
                out.unicodeScalars.append(Unicode.Scalar(byte))
            } else {
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    /// Builds `name=value&…` in the given order.
    public static func query(_ items: [(String, String)]) -> String {
        items.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
    }

    /// Decodes `%XX` escapes. With `plusAsSpace`, a bare `+` is a space (form encoding, what
    /// `URLSearchParams` does).
    static func percentDecode(_ s: Substring, plusAsSpace: Bool = false) -> [UInt8] {
        let bytes = Array(s.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            if bytes[i] == UInt8(ascii: "%"), i + 2 < bytes.count,
               let hi = hexValue(bytes[i + 1]), let lo = hexValue(bytes[i + 2]) {
                out.append(hi << 4 | lo)
                i += 3
            } else if plusAsSpace, bytes[i] == UInt8(ascii: "+") {
                out.append(UInt8(ascii: " "))
                i += 1
            } else {
                out.append(bytes[i])
                i += 1
            }
        }
        return out
    }

    private static func hexValue(_ b: UInt8) -> UInt8? {
        switch b {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): b - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): b - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): b - UInt8(ascii: "A") + 10
        default: nil
        }
    }

    private static func isUnreserved(_ b: UInt8) -> Bool {
        switch b {
        case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"),
             UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "~"):
            true
        default:
            false
        }
    }
}
