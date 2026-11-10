// Copyright (c) 2026 Wilder Lopez. MIT License.

import CryptoKit
import Foundation
import Testing
@testable import NonGrataAdminKit

@MainActor
@Suite("Request authenticators")
struct AuthenticatorTests {
    private func authenticator(_ store: SoftwareKeyStore) throws -> DeviceSignatureAuthenticator {
        try store.importKey(tag: "k", rawPrivateKey: Vectors.privateKey)
        return DeviceSignatureAuthenticator(
            deviceID: Vectors.deviceID, keyTag: "k", keyStore: store,
            now: { Date(milliseconds: Vectors.timestamp) },
            randomBytes: { _ in Vectors.nonceBytes }
        )
    }

    @Test("Adds the four headers and a signature of the canonical string")
    func signsGoldenRequest() async throws {
        let store = SoftwareKeyStore()
        let auth = try authenticator(store)
        let url = try #require(URL(string:
            "https://NonGrata-MyApp.Example.Workers.dev/v1/admin/checks?since=1762704000000&app=myapp&blocked=1&note=a%20b%2bc&x=%7e&name=caf%c3%a9&b=2&b=1&empty&ref=7F3A9C21"))
        let signed = try await auth.authenticate(
            HTTPRequest(method: .get, url: url, headers: ["Authorization": "Bearer stale"]), use: .read
        )

        #expect(signed.header("NonGrata-Device") == Vectors.deviceID)
        #expect(signed.header("NonGrata-Timestamp") == "1762790400000")
        #expect(signed.header("NonGrata-Nonce") == Vectors.nonce)
        #expect(signed.header("Authorization") == nil, "exactly one identity per request")

        let signature = try #require(signed.header("NonGrata-Signature").flatMap(Base64URL.decode))
        #expect(signature.count == 64)
        // The same canonical string the golden vector pins down (its SHA-256 came from shasum).
        let canonical = try CanonicalRequest.string(
            method: .get, url: url, timestamp: Vectors.timestamp, nonce: Vectors.nonce, deviceID: Vectors.deviceID, body: nil
        )
        #expect(Digest.sha256Hex(Data(canonical.utf8)) == "cb1bb505f93ebd8596c8915c61258b7aa380217c9cefa94523c20d96f5b1cfc8")
        let publicKey = try P256.Signing.PublicKey(x963Representation: Data(hex: Vectors.publicKeyHex))
        #expect(publicKey.isValidSignature(try .init(rawRepresentation: signature), for: Data(canonical.utf8)))
        #expect(store.signatures.map(\.use) == [.read])
    }

    @Test("The body is covered: a changed body no longer verifies")
    func bodyIsSigned() async throws {
        let store = SoftwareKeyStore()
        let auth = try authenticator(store)
        let url = try #require(URL(string: "https://w.example.com/v1/admin/ban"))
        let body = Data(#"{"app":"myapp"}"#.utf8)
        let signed = try await auth.authenticate(HTTPRequest(method: .post, url: url, body: body), use: .mutation)
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: Base64URL.decode(signed.header("NonGrata-Signature")!)!)
        let publicKey = try P256.Signing.PublicKey(x963Representation: Data(hex: Vectors.publicKeyHex))

        func canonical(_ body: Data) throws -> Data {
            Data(try CanonicalRequest.string(method: .post, url: url, timestamp: Vectors.timestamp, nonce: Vectors.nonce,
                                             deviceID: Vectors.deviceID, body: body).utf8)
        }
        #expect(publicKey.isValidSignature(signature, for: try canonical(body)))
        #expect(!publicKey.isValidSignature(signature, for: try canonical(Data(#"{"app":"other"}"#.utf8))))
        #expect(store.signatures.map(\.use) == [.mutation])
    }

    @Test("Every request gets a new 16-byte nonce with the real generator")
    func freshNonces() async throws {
        let store = SoftwareKeyStore()
        _ = try store.createKey(tag: "k")
        let auth = DeviceSignatureAuthenticator(deviceID: "d", keyTag: "k", keyStore: store)
        let request = HTTPRequest(method: .get, url: URL(string: "https://w.example.com/v1/admin/me")!)
        var nonces: Set<String> = []
        for _ in 0..<20 {
            let nonce = try #require(try await auth.authenticate(request, use: .read).header("NonGrata-Nonce"))
            #expect(Base64URL.decode(nonce)?.count == 16)
            nonces.insert(nonce)
        }
        #expect(nonces.count == 20)
    }

    @Test("A cancelled Face ID fails the request before anything is sent")
    func cancelledAuthentication() async throws {
        let store = SoftwareKeyStore()
        let auth = try authenticator(store)
        store.failure = .authenticationFailed
        let transport = FakeTransport(.status(200, "{}"))
        let client = AdminClient(baseURL: URL(string: "https://w.example.com")!, transport: transport, authenticator: auth)
        await #expect(throws: SigningKeyError.authenticationFailed) {
            _ = try await client.ban(BanRequest(app: "myapp", kind: .idfv, identifier: .value("X")))
        }
        #expect(transport.requests.isEmpty)
    }

    @Test("A lost key is reported once per failure, and other failures are not", arguments: [
        (SigningKeyError.keyInvalidated, true), (.keyNotFound, true), (.authenticationFailed, false), (.system("x"), false),
    ])
    func keyLost(failure: SigningKeyError, reported: Bool) async throws {
        let store = SoftwareKeyStore()
        _ = try store.createKey(tag: "k")
        store.failure = failure
        var lost: [SigningKeyError] = []
        let auth = DeviceSignatureAuthenticator(deviceID: "d", keyTag: "k", keyStore: store, onKeyLost: { lost.append($0) })
        let request = HTTPRequest(method: .get, url: URL(string: "https://w.example.com/v1/admin/me")!)
        await #expect(throws: failure) { _ = try await auth.authenticate(request, use: .read) }
        #expect(lost == (reported ? [failure] : []))
    }

    @Test("Bearer token: Authorization only, no device headers")
    func bearer() async throws {
        let auth = BearerTokenAuthenticator(token: "secret-token")
        let request = HTTPRequest(method: .get, url: URL(string: "https://w.example.com/v1/admin/log?app=a")!,
                                  headers: ["NonGrata-Device": "x", "Accept": "application/json"])
        let out = try await auth.authenticate(request, use: .read)
        #expect(out.header("authorization") == "Bearer secret-token")
        #expect(out.header("NonGrata-Device") == nil)
        #expect(out.header("Accept") == "application/json")
    }
}
