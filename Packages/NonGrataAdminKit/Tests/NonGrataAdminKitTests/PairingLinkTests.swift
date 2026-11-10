// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation
import Testing
@testable import NonGrataAdminKit

@Suite("Pairing link")
struct PairingLinkTests {
    static let id = Vectors.pairingID
    static let secret = Vectors.secret
    /// 1_800_000_300 s: five minutes after the tests' clock (1_800_000_000 s).
    static let exp = "1800000300000"
    /// Exactly the shape of DEVICE-PAIRING.md section 2.1.
    static let good = "nongrata://pair?v=1&url=https%3A%2F%2Fnongrata-myapp.example.workers.dev&id=\(id)&secret=\(secret)&role=admin&exp=\(exp)"

    @Test("Parses the link of DEVICE-PAIRING.md section 2.1")
    func parses() throws {
        let link = try PairingLink(parsing: Self.good)
        #expect(link.workerURL.absoluteString == "https://nongrata-myapp.example.workers.dev")
        #expect(link.host == "nongrata-myapp.example.workers.dev")
        #expect(link.pairingID == Self.id)
        #expect(link.secret == Self.secret)
        #expect(link.role == .admin)
        #expect(link.expiresAt == Date(milliseconds: 1_800_000_300_000))
        #expect(!link.isLocalHTTP)
    }

    @Test("Plain http only for localhost and 127.0.0.1, any port", arguments: [
        ("http%3A%2F%2Flocalhost%3A8787", "http://localhost:8787", "localhost:8787"),
        ("http%3A%2F%2F127.0.0.1%3A8787", "http://127.0.0.1:8787", "127.0.0.1:8787"),
        ("http%3A%2F%2Flocalhost", "http://localhost", "localhost"),
        ("http%3A%2F%2FLOCALHOST%3A80", "http://localhost", "localhost"),
    ])
    func localHTTP(url: String, origin: String, host: String) throws {
        let link = try PairingLink(parsing: Self.replacing("url", with: url))
        #expect(link.workerURL.absoluteString == origin)
        #expect(link.host == host)
        #expect(link.isLocalHTTP)
    }

    @Test("Tolerates field order, an unknown field, a trailing slash and surrounding whitespace")
    func tolerant() throws {
        let link = try PairingLink(parsing:
            "  NonGrata://PAIR?role=read&exp=\(Self.exp)&secret=\(Self.secret)&future=1&id=\(Self.id)&url=https://W.Example.com:8443/&v=1\n")
        #expect(link.role == .read)
        #expect(link.host == "w.example.com:8443")
        #expect(link.workerURL.absoluteString == "https://w.example.com:8443")
    }

    @Test("Port 443 is not shown")
    func defaultPort() throws {
        let link = try PairingLink(parsing: Self.good.replacingOccurrences(of: "workers.dev&", with: "workers.dev%3A443&"))
        #expect(link.host == "nongrata-myapp.example.workers.dev")
    }

    @Test("Never prints the secret")
    func redacted() throws {
        let link = try PairingLink(parsing: Self.good)
        #expect(!"\(link)".contains(Self.secret))
        #expect(!String(reflecting: link).contains(Self.secret))
    }

    static func replacing(_ field: String, with value: String?) -> String {
        var parts = ["v=1", "url=https%3A%2F%2Fw.example.com", "id=\(id)", "secret=\(secret)", "role=admin", "exp=\(exp)"]
        parts.removeAll { $0.hasPrefix("\(field)=") }
        if let value { parts.append("\(field)=\(value)") }
        return "nongrata://pair?" + parts.joined(separator: "&")
    }

    @Test("Rejections", arguments: [
        ("https scheme", "https://pair?v=1", PairingLink.Failure.notAPairingLink),
        ("other host", "nongrata://claim?v=1&url=https%3A%2F%2Fw.example.com&id=\(id)&secret=\(secret)&role=admin&exp=1", .notAPairingLink),
        ("a path", "nongrata://pair/x?v=1&url=https%3A%2F%2Fw.example.com&id=\(id)&secret=\(secret)&role=admin&exp=1", .notAPairingLink),
        ("a fragment", good + "#x", .notAPairingLink),
        ("no query", "nongrata://pair", .notAPairingLink),
        ("version 2", replacing("v", with: "2"), .unsupportedVersion),
        ("no version", replacing("v", with: nil), .missingField("v")),
        ("no url", replacing("url", with: nil), .missingField("url")),
        ("empty id", replacing("id", with: ""), .missingField("id")),
        ("no secret", replacing("secret", with: nil), .missingField("secret")),
        ("no role", replacing("role", with: nil), .missingField("role")),
        ("http url", replacing("url", with: "http%3A%2F%2Fw.example.com"), .invalidWorkerURL),
        ("http to a LAN address", replacing("url", with: "http%3A%2F%2F192.168.1.10%3A8787"), .invalidWorkerURL),
        ("http to a localhost lookalike", replacing("url", with: "http%3A%2F%2Flocalhost.example.com"), .invalidWorkerURL),
        ("ftp url", replacing("url", with: "ftp%3A%2F%2Fw.example.com"), .invalidWorkerURL),
        ("no exp", replacing("exp", with: nil), .missingField("exp")),
        ("exp not a number", replacing("exp", with: "soon"), .invalidExpiry),
        ("negative exp", replacing("exp", with: "-1"), .invalidExpiry),
        ("exp with 16 digits", replacing("exp", with: "1000000000000000"), .invalidExpiry),
        ("url with a path", replacing("url", with: "https%3A%2F%2Fw.example.com%2Fv1"), .invalidWorkerURL),
        ("url with a query", replacing("url", with: "https%3A%2F%2Fw.example.com%3Fa%3D1"), .invalidWorkerURL),
        ("url with a user", replacing("url", with: "https%3A%2F%2Fu%40w.example.com"), .invalidWorkerURL),
        ("url with a fragment", replacing("url", with: "https%3A%2F%2Fw.example.com%23f"), .invalidWorkerURL),
        ("url without host", replacing("url", with: "https%3A%2F%2F"), .invalidWorkerURL),
        ("url percent-encoded host", replacing("url", with: "https%3A%2F%2Fw%2525x.example.com"), .invalidWorkerURL),
        ("not a url", replacing("url", with: "nongrata"), .invalidWorkerURL),
        ("id too short", replacing("id", with: "EBESExQVFhcYGRobHB0e"), .invalidID),
        ("id 17 bytes", replacing("id", with: "EBESExQVFhcYGRobHB0eHyA"), .invalidID),
        ("id with padding", replacing("id", with: "EBESExQVFhcYGRobHB0eHw%3D%3D"), .invalidID),
        ("id standard alphabet", replacing("id", with: "EBESExQVFhcYGRobHB0e%2Bw"), .invalidID),
        ("secret too short", replacing("secret", with: "qqqq"), .invalidSecret),
        ("secret not canonical", replacing("secret", with: "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqr"), .invalidSecret),
        ("unknown role", replacing("role", with: "owner"), .invalidRole),
        ("uppercase role", replacing("role", with: "ADMIN"), .invalidRole),
        ("duplicate id", good + "&id=\(id)", .duplicateField("id")),
        ("duplicate url", good + "&url=https%3A%2F%2Fevil.example.com", .duplicateField("url")),
    ])
    func rejects(name: String, input: String, failure: PairingLink.Failure) {
        #expect(throws: failure, "\(name)") { try PairingLink(parsing: input) }
    }

    @Test("Rejects a link longer than 2048 bytes")
    func tooLong() {
        #expect(throws: PairingLink.Failure.tooLong) {
            try PairingLink(parsing: Self.good + "&pad=" + String(repeating: "a", count: 2048))
        }
    }
}
