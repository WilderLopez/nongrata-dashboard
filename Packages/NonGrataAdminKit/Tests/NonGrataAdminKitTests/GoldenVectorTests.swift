// Copyright (c) 2026 Wilder Lopez. MIT License.

import CryptoKit
import Foundation
import Testing
@testable import NonGrataAdminKit

/// Golden vectors for DEVICE-PAIRING.md. The expected values were computed outside Swift, with
/// `printf … | shasum -a 256`, shell arithmetic and `openssl`, so a mistake in the Swift code
/// cannot hide in the expectations. A Worker implementation can reuse them.
@Suite("Golden vectors")
struct GoldenVectorTests {
    // MARK: Canonical string (section 3.2)

    @Test("GET with an unsorted, oddly encoded query")
    func canonicalGet() throws {
        let url = try #require(URL(string:
            "https://NonGrata-MyApp.Example.Workers.dev/v1/admin/checks?since=1762704000000&app=myapp&blocked=1&note=a%20b%2bc&x=%7e&name=caf%c3%a9&b=2&b=1&empty&ref=7F3A9C21"))
        let canonical = try CanonicalRequest.string(
            method: .get, url: url, timestamp: Vectors.timestamp, nonce: Vectors.nonce, deviceID: Vectors.deviceID, body: nil
        )
        #expect(canonical == """
            NONGRATA-SIG-V1
            GET
            nongrata-myapp.example.workers.dev
            /v1/admin/checks
            app=myapp&b=1&b=2&blocked=1&empty=&name=caf%C3%A9&note=a%20b%2Bc&ref=7F3A9C21&since=1762704000000&x=~
            1762790400000
            AAECAwQFBgcICQoLDA0ODw
            dev_7sK2
            e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
            """)
        // shasum -a 256 of the same text written with printf (no trailing newline).
        #expect(Digest.sha256Hex(Data(canonical.utf8)) == "cb1bb505f93ebd8596c8915c61258b7aa380217c9cefa94523c20d96f5b1cfc8")
    }

    @Test("POST with a body and a non-default port")
    func canonicalPost() throws {
        let body = Data(#"{"app":"myapp","kind":"idfv","note":"spam","value":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F"}"#.utf8)
        // printf '%s' "$BODY" | shasum -a 256
        #expect(Digest.sha256Hex(body) == "2b2dee17f8ffd83cb8d08bc4808fb9f8e8f93d878a18756f504af2cd518b1865")
        let canonical = try CanonicalRequest.string(
            method: .post, url: try #require(URL(string: "https://localhost:8443/v1/admin/ban")),
            timestamp: Vectors.timestamp, nonce: Vectors.nonce, deviceID: Vectors.deviceID, body: body
        )
        #expect(canonical.split(separator: "\n", omittingEmptySubsequences: false).count == 9)
        #expect(canonical.contains("\nlocalhost:8443\n/v1/admin/ban\n\n1762790400000\n"))
        #expect(Digest.sha256Hex(Data(canonical.utf8)) == "edc3ca6ea80080d9c97a6b59168ca4e777879de5a6fca1fb71ccc3658fcf2c1e")
    }

    @Test("The default port is dropped and an empty query is an empty line")
    func canonicalDefaultPort() throws {
        let canonical = try CanonicalRequest.string(
            method: .get, url: try #require(URL(string: "https://EXAMPLE.com:443/v1/admin/me")),
            timestamp: Vectors.timestamp, nonce: Vectors.nonce, deviceID: Vectors.deviceID, body: nil
        )
        #expect(Digest.sha256Hex(Data(canonical.utf8)) == "fc267578a09a17208dac3947f4c7d674ea21d98cec5b7c5cbd3cb3e6b80e09d5")
        #expect(!canonical.hasSuffix("\n"))
    }

    @Test("Canonical query rules", arguments: [
        ("", ""),
        ("a=1", "a=1"),
        ("b=2&a=1", "a=1&b=2"),
        ("a=2&a=10&a=1", "a=1&a=10&a=2"),        // byte order of the encoded value
        ("a=1&&b=2&", "a=1&b=2"),                // empty pairs skipped
        ("flag", "flag="),                        // no '=' is an empty value
        ("k=a=b", "k=a%3Db"),                     // only the first '=' splits
        ("k=%41%2d%2E%5f%7E", "k=A-._~"),         // unreserved are decoded
        ("k=%2f%3F%26", "k=%2F%3F%26"),           // reserved stay encoded, in uppercase
        ("k=a+b", "k=a%20b"),                     // a bare '+' is a space, as URLSearchParams reads it
        ("k=a%2Bb", "k=a%2Bb"),                   // a literal plus is %2B
        ("k=%zz%4", "k=%25zz%254"),               // invalid escapes kept literally
        ("%C3%B1=%F0%9F%9B%A1", "%C3%B1=%F0%9F%9B%A1"),
        // The same case as NonGrata's spec/device-signature-vectors.json (Worker side).
        ("note=a+b&z=%7E&b=2&b=10&%C3%B1=%E2%9C%93&empty=&a*=x!", "%C3%B1=%E2%9C%93&a%2A=x%21&b=10&b=2&empty=&note=a%20b&z=~"),
    ])
    func canonicalQuery(input: String, expected: String) {
        #expect(CanonicalRequest.canonicalQuery(input) == expected)
    }

    // MARK: Pairing (sections 2.2 and 2.3)

    @Test("Verification code")
    func verificationCode() {
        // printf 'NONGRATA-VERIFY-V1\n%s\n%s' "$ID" "$PK" | shasum -a 256 → f940744c…;
        // 0xf940744c % 1000000 = 750860.
        #expect(PairingCrypto.verificationCode(pairingID: Vectors.pairingID, publicKey: Vectors.publicKey) == "750860")
        // An id found by a shell loop whose code needs padding: 0x96eb6331 % 1000000 = 8753.
        #expect(PairingCrypto.verificationCode(pairingID: "AAAAAAAAAAAAAAAAAAAAEA", publicKey: Vectors.publicKey) == "008753")
        #expect(PairingCrypto.formatted("008753") == "008 753")
    }

    @Test("Proof message")
    func proofMessage() {
        let message = PairingCrypto.proofMessage(pairingID: Vectors.pairingID, publicKey: Vectors.publicKey)
        // printf 'NONGRATA-PAIR-V1\n%s\n%s' "$ID" "$PK" | shasum -a 256
        #expect(Digest.sha256Hex(message) == "43b62ecdf677611784e8d516fd6732ce83c6470fdf3c1cf93ad5e1af2e4ff3e1")
    }

    @Test("The test key matches openssl's public point and its base64url")
    func testKey() throws {
        let key = try P256.Signing.PrivateKey(rawRepresentation: Vectors.privateKey)
        #expect(key.publicKey.x963Representation.hex == Vectors.publicKeyHex)
        #expect(Base64URL.encode(key.publicKey.x963Representation) == Vectors.publicKey)
        #expect(Base64URL.decode(Vectors.pairingID) == Data((0x10...0x1f).map { UInt8($0) }))
        #expect(Base64URL.decode(Vectors.nonce) == Vectors.nonceBytes)
        #expect(Base64URL.decode(Vectors.secret) == Data(repeating: 0xaa, count: 32))
    }

    // MARK: Signatures made by openssl (section 3.3)

    /// `openssl dgst -sha256 -sign key.pem` of the canonical string of `canonicalGet`, picked by a
    /// shell loop to cover each DER shape; the raw form was cut out of the DER by hand in shell.
    static let opensslSignatures: [(name: String, der: String, raw: String)] = [
        ("r and s with a leading 0x00",
         "3046022100c3e089b0679ac04983be0fb38af3c6f473a87ffaba91deaf06e03a6b3c59c995022100cd9baafd800a141e98ca740f587067c75c9cae667d1bca5b3666c1c00140db3b",
         "c3e089b0679ac04983be0fb38af3c6f473a87ffaba91deaf06e03a6b3c59c995cd9baafd800a141e98ca740f587067c75c9cae667d1bca5b3666c1c00140db3b"),
        ("32-byte r and s",
         "30440220302afb4937b6def41af3ec062eec17650530ca21e315b07ac8805c78a7bdfdef02204e1b299ed2da6660282a2f2d7788991f1de2b6690a7cb8005d27d0c2b7ecb118",
         "302afb4937b6def41af3ec062eec17650530ca21e315b07ac8805c78a7bdfdef4e1b299ed2da6660282a2f2d7788991f1de2b6690a7cb8005d27d0c2b7ecb118"),
        ("31-byte r",
         "3043021f50807370af56baa7609a40cfda919c9f3897895af370c1d4eccbfaf66852be0220302aca9746ad2897043f5f3425fa60a4b92b140c969a3e42aa45f3a1f3505c52",
         "0050807370af56baa7609a40cfda919c9f3897895af370c1d4eccbfaf66852be302aca9746ad2897043f5f3425fa60a4b92b140c969a3e42aa45f3a1f3505c52"),
        ("31-byte s",
         "304302202f96f6f97db3924b38a701e295c10f54684ef416d0fffd7acb43e66a78e3d323021f2bc4b811eb9eb95030fc87129b794b32d9d5d8a1523065b8778c1279175b82",
         "2f96f6f97db3924b38a701e295c10f54684ef416d0fffd7acb43e66a78e3d323002bc4b811eb9eb95030fc87129b794b32d9d5d8a1523065b8778c1279175b82"),
    ]

    @Test("openssl DER signatures convert to raw r||s that CryptoKit verifies", arguments: opensslSignatures.map(\.name))
    func opensslSignature(name: String) throws {
        let vector = try #require(Self.opensslSignatures.first { $0.name == name })
        let raw = try ECDSASignature.raw(fromDER: Data(hex: vector.der))
        #expect(raw.count == 64)
        #expect(raw.hex == vector.raw)

        let url = try #require(URL(string:
            "https://NonGrata-MyApp.Example.Workers.dev/v1/admin/checks?since=1762704000000&app=myapp&blocked=1&note=a%20b%2bc&x=%7e&name=caf%c3%a9&b=2&b=1&empty&ref=7F3A9C21"))
        let canonical = try CanonicalRequest.string(
            method: .get, url: url, timestamp: Vectors.timestamp, nonce: Vectors.nonce, deviceID: Vectors.deviceID, body: nil
        )
        let publicKey = try P256.Signing.PublicKey(x963Representation: Data(hex: Vectors.publicKeyHex))
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: raw)
        #expect(publicKey.isValidSignature(signature, for: Data(canonical.utf8)))
        // And back: the minimal DER of the raw form is what openssl wrote.
        #expect(try ECDSASignature.der(fromRaw: raw).hex == vector.der)
    }
}
