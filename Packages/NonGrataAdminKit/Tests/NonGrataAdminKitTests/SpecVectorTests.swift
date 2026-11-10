// Copyright (c) 2026 Wilder Lopez. MIT License.

import CryptoKit
import Foundation
import Testing
@testable import NonGrataAdminKit

/// NonGrata's own vectors (`spec/device-signature-vectors.json`, computed with openssl and
/// shasum), the same file the Worker's tests read. `scripts/check-vectors.sh` keeps this copy
/// identical to the Worker's, so the two sides cannot drift.
struct SpecVectors: Decodable, Sendable {
    struct Key: Decodable, Sendable {
        var private_key_d_hex: String
        var public_key: String
    }

    struct Pairing: Decodable, Sendable {
        var id: String
        var public_key: String
        var proof_message: String
        var proof: String
        var proof_der: String
        var verification_message: String
        var verification_sha256: String
        var verification_code: String
    }

    struct Request: Decodable, Sendable, CustomTestStringConvertible {
        var name: String
        var method: String
        var url: String
        var headers: [String: String]
        var body: String?
        var body_sha256: String
        var canonical: String
        var signature: String
        var signature_der: String

        var testDescription: String { name }
    }

    struct Code: Decodable, Sendable, CustomTestStringConvertible {
        var name: String
        var id: String
        var public_key: String
        var sha256: String
        var code: String

        var testDescription: String { name }
    }

    var key: Key
    var pairing: Pairing
    var requests: [Request]
    var verification_codes: [Code]

    static let shared: SpecVectors = {
        let url = Bundle.module.url(forResource: "device-signature-vectors", withExtension: "json")!
        return try! JSONDecoder().decode(SpecVectors.self, from: Data(contentsOf: url))
    }()

    var publicKey: P256.Signing.PublicKey {
        get throws { try P256.Signing.PublicKey(x963Representation: Base64URL.decode(key.public_key) ?? Data()) }
    }
}

@Suite("NonGrata's signature vectors")
struct SpecVectorTests {
    let vectors = SpecVectors.shared

    @Test("The test key's public point")
    func key() throws {
        let privateKey = try P256.Signing.PrivateKey(rawRepresentation: Data(hex: vectors.key.private_key_d_hex))
        #expect(Base64URL.encode(privateKey.publicKey.x963Representation) == vectors.key.public_key)
    }

    @Test("Canonical string, body hash, signature and DER of every request", arguments: SpecVectors.shared.requests)
    func request(_ r: SpecVectors.Request) throws {
        let body = r.body.map { Data($0.utf8) }
        #expect(Digest.sha256Hex(body ?? Data()) == r.body_sha256)
        let method = try #require(HTTPRequest.Method(rawValue: r.method))
        let url = try #require(URL(string: r.url))
        let timestamp = try #require(r.headers["NonGrata-Timestamp"].flatMap { Int64($0) })
        let nonce = try #require(r.headers["NonGrata-Nonce"])
        let deviceID = try #require(r.headers["NonGrata-Device"])
        let canonical = try CanonicalRequest.string(
            method: method, url: url, timestamp: timestamp, nonce: nonce, deviceID: deviceID, body: body
        )
        #expect(canonical == r.canonical)

        let raw = try #require(Base64URL.decode(r.signature))
        #expect(try vectors.publicKey.isValidSignature(.init(rawRepresentation: raw), for: Data(r.canonical.utf8)))
        let der = try #require(Base64URL.decode(r.signature_der))
        #expect(try ECDSASignature.raw(fromDER: der) == raw)
    }

    @MainActor
    @Test("Our authenticator signs each request so that the Worker's key verifies it", arguments: SpecVectors.shared.requests)
    func ourSignature(_ r: SpecVectors.Request) async throws {
        let store = SoftwareKeyStore()
        try store.importKey(tag: "k", rawPrivateKey: Data(hex: vectors.key.private_key_d_hex))
        let nonce = try #require(r.headers["NonGrata-Nonce"])
        let deviceID = try #require(r.headers["NonGrata-Device"])
        let method = try #require(HTTPRequest.Method(rawValue: r.method))
        let url = try #require(URL(string: r.url))
        let auth = DeviceSignatureAuthenticator(
            deviceID: deviceID, keyTag: "k", keyStore: store,
            now: { Date(milliseconds: Int64(r.headers["NonGrata-Timestamp"]!)!) },
            randomBytes: { _ in Base64URL.decode(nonce)! }
        )
        let request = HTTPRequest(method: method, url: url, body: r.body.map { Data($0.utf8) })
        let signed = try await auth.authenticate(request, use: .read)
        for (name, value) in r.headers {
            #expect(signed.header(name) == value)
        }
        let signature = try #require(signed.header("NonGrata-Signature").flatMap(Base64URL.decode))
        #expect(try vectors.publicKey.isValidSignature(.init(rawRepresentation: signature), for: Data(r.canonical.utf8)))
    }

    @Test("Claim proof and verification code")
    func pairing() throws {
        let p = vectors.pairing
        let message = PairingCrypto.proofMessage(pairingID: p.id, publicKey: p.public_key)
        #expect(message == Data(p.proof_message.utf8))
        let proof = try #require(Base64URL.decode(p.proof))
        #expect(try vectors.publicKey.isValidSignature(.init(rawRepresentation: proof), for: message))
        let proofDER = try #require(Base64URL.decode(p.proof_der))
        #expect(try ECDSASignature.raw(fromDER: proofDER) == proof)
        #expect(Digest.sha256Hex(Data(p.verification_message.utf8)) == p.verification_sha256)
        #expect(PairingCrypto.verificationCode(pairingID: p.id, publicKey: p.public_key) == p.verification_code)
    }

    @Test("Verification codes", arguments: SpecVectors.shared.verification_codes)
    func code(_ v: SpecVectors.Code) {
        #expect(Digest.sha256Hex(Data("NONGRATA-VERIFY-V1\n\(v.id)\n\(v.public_key)".utf8)) == v.sha256)
        #expect(PairingCrypto.verificationCode(pairingID: v.id, publicKey: v.public_key) == v.code)
    }
}
