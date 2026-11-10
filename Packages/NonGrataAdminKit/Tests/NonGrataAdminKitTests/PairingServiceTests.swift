// Copyright (c) 2026 Wilder Lopez. MIT License.

import CryptoKit
import Foundation
import Testing
@testable import NonGrataAdminKit

@MainActor
@Suite("Pairing service")
struct PairingServiceTests {
    let link = try! PairingLink(parsing: PairingLinkTests.good)
    let keys = SoftwareKeyStore()
    let store = SecretStoragePairedWorkerStore(storage: InMemorySecretStorage())
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func service(_ transport: FakeTransport, now: @escaping () -> Date = { Date(timeIntervalSince1970: 1_800_000_000) },
                         sleeps: Counter = Counter()) -> PairingService {
        PairingService(transport: transport, keyStore: keys, store: store, now: now,
                       sleep: { _ in sleeps.count += 1 }, makeKeyTag: { "tag-1" })
    }

    /// The claim answer with the code the device should compute for the key in `keys`.
    private func claimReply(role: String = "admin", code: String? = nil) throws -> FakeTransport.Reply {
        let publicKey = Base64URL.encode(try keys.publicKey(tag: "tag-1"))
        let code = code ?? PairingCrypto.verificationCode(pairingID: link.pairingID, publicKey: publicKey)
        return .status(200, #"{"device_id":"dev-1","role":"\#(role)","verification_code":"\#(code)"}"#)
    }

    /// A transport whose claim reply is computed once the key exists.
    private final class ClaimTransport: HTTPTransport {
        var reply: (() throws -> FakeTransport.Reply)?
        var requests: [HTTPRequest] = []
        func send(_ request: HTTPRequest) async throws -> HTTPResponse {
            requests.append(request)
            guard case .status(let s, let b) = try reply!() else { throw URLError(.badServerResponse) }
            return HTTPResponse(status: s, body: Data(b.utf8))
        }
    }

    @Test("Claims with the public key, a valid proof and the secret, then saves a pending Worker")
    func claim() async throws {
        let transport = ClaimTransport()
        transport.reply = { try self.claimReply() }
        let service = PairingService(transport: transport, keyStore: keys, store: store, now: { self.start },
                                     makeKeyTag: { "tag-1" })
        let worker = try await service.claim(link, deviceName: "  Ana's iPhone ", platform: .ios)

        let request = try #require(transport.requests.first)
        #expect(request.url.absoluteString == "https://nongrata-myapp.example.workers.dev/v1/pair/claim")
        #expect(request.header("Authorization") == nil && request.header("NonGrata-Device") == nil)
        let body = try #require(request.bodyJSON)
        #expect(body["id"] as? String == link.pairingID)
        #expect(body["secret"] as? String == link.secret)
        #expect(body["name"] as? String == "Ana's iPhone")
        #expect(body["platform"] as? String == "ios")

        let publicKeyString = try #require(body["public_key"] as? String)
        let publicKey = try #require(Base64URL.decode(publicKeyString))
        #expect(publicKey.count == 65 && publicKey.first == 0x04)
        let proof = try #require((body["proof"] as? String).flatMap(Base64URL.decode))
        #expect(proof.count == 64)
        let verifier = try P256.Signing.PublicKey(x963Representation: publicKey)
        #expect(verifier.isValidSignature(try .init(rawRepresentation: proof),
                                          for: Data("NONGRATA-PAIR-V1\n\(link.pairingID)\n\(publicKeyString)".utf8)))
        #expect(keys.signatures.map(\.use) == [.pairing])

        #expect(worker.isPending && worker.deviceID == "dev-1" && worker.role == .admin)
        #expect(worker.pendingVerificationCode == PairingCrypto.verificationCode(pairingID: link.pairingID, publicKey: publicKeyString))
        // The link's exp (five minutes away) wins over the 10-minute cap.
        #expect(worker.pendingUntil == Date(milliseconds: 1_800_000_300_000))
        #expect(try store.all() == [worker])
    }

    @Test("The Worker's role wins over the link's")
    func workerRoleWins() async throws {
        let transport = ClaimTransport()
        transport.reply = { try self.claimReply(role: "read") }
        let service = PairingService(transport: transport, keyStore: keys, store: store, makeKeyTag: { "tag-1" })
        #expect(try await service.claim(link, deviceName: "x", platform: .macos).role == .read)
    }

    @Test("A different code from the Worker deletes the key and saves nothing")
    func codeMismatch() async throws {
        let transport = ClaimTransport()
        transport.reply = { try self.claimReply(code: "000000") }
        let service = PairingService(transport: transport, keyStore: keys, store: store, makeKeyTag: { "tag-1" })
        await #expect(throws: PairingError.verificationCodeMismatch) {
            _ = try await service.claim(link, deviceName: "x", platform: .ios)
        }
        #expect(!keys.hasKey(tag: "tag-1"))
        #expect(try store.all().isEmpty)
    }

    @Test("An invalid pairing deletes the key")
    func invalidPairing() async throws {
        let service = service(FakeTransport(.status(400, #"{"error":"invalid pairing"}"#)))
        await #expect(throws: AdminError.invalidPairing) { _ = try await service.claim(link, deviceName: "x", platform: .ios) }
        #expect(!keys.hasKey(tag: "tag-1"))
    }

    @Test("A cancelled Face ID deletes the key and sends nothing")
    func cancelledProof() async throws {
        keys.failure = .authenticationFailed
        let transport = FakeTransport()
        let service = service(transport)
        await #expect(throws: SigningKeyError.authenticationFailed) { _ = try await service.claim(link, deviceName: "x", platform: .ios) }
        #expect(transport.requests.isEmpty && !keys.hasKey(tag: "tag-1"))
    }

    // MARK: Waiting for approval

    private func pendingWorker() throws -> PairedWorker {
        _ = try keys.createKey(tag: "tag-1")
        let worker = PairedWorker(url: link.workerURL, credential: .device(deviceID: "dev-1", role: .admin, keyTag: "tag-1"),
                                  addedAt: start, pendingVerificationCode: "123456", pendingUntil: start.addingTimeInterval(600))
        try store.save(worker)
        return worker
    }

    private func me(_ status: String, role: String = "admin") -> FakeTransport.Reply {
        .status(200, #"{"device_id":"dev-1","name":"x","platform":"ios","role":"\#(role)","status":"\#(status)","created_at":1}"#)
    }

    private func signedClient(_ transport: FakeTransport) -> AdminClient {
        AdminClient(baseURL: link.workerURL, transport: transport,
                    authenticator: DeviceSignatureAuthenticator(deviceID: "dev-1", keyTag: "tag-1", keyStore: keys))
    }

    @Test("Polls me until active, skipping a transient error, and stores the approved role")
    func waitsForApproval() async throws {
        let worker = try pendingWorker()
        let transport = FakeTransport(me("pending"), .failure(URLError(.networkConnectionLost)), me("pending"), me("active", role: "read"))
        let sleeps = Counter()
        let active = try await service(transport, sleeps: sleeps).waitForApproval(of: worker, client: signedClient(transport))
        #expect(!active.isPending && active.role == .read)
        #expect(sleeps.count == 3)
        #expect(try store.all() == [active])
        #expect(transport.requests.allSatisfy { $0.url.path() == "/v1/admin/me" && $0.header("NonGrata-Signature") != nil })
    }

    @Test("A 401 while pending (code rejected in the CLI, or expired) deletes the key and the entry")
    func rejected() async throws {
        let worker = try pendingWorker()
        let transport = FakeTransport(me("pending"), .status(401, #"{"error":"unauthorized"}"#))
        await #expect(throws: PairingError.rejected) {
            _ = try await service(transport).waitForApproval(of: worker, client: signedClient(transport))
        }
        #expect(!keys.hasKey(tag: "tag-1"))
        #expect(try store.all().isEmpty)
    }

    @Test("Approval in the last poll before exp still counts")
    func approvedJustInTime() async throws {
        let worker = try pendingWorker()
        let transport = FakeTransport(me("active"))
        let late = PairingService(transport: transport, keyStore: keys, store: store,
                                  now: { self.start.addingTimeInterval(601) }, sleep: { _ in })
        let active = try await late.waitForApproval(of: worker, client: signedClient(transport))
        #expect(!active.isPending)
    }

    @Test("Gives up at the pairing's exp, deleting the key and the entry")
    func expires() async throws {
        let worker = try pendingWorker()
        let clock = Counter()
        let transport = FakeTransport()
        transport.fallback = me("pending")
        let service = PairingService(
            transport: transport, keyStore: keys, store: store,
            now: { self.start.addingTimeInterval(Double(clock.count) * 120) },
            sleep: { _ in clock.count += 1 }
        )
        await #expect(throws: PairingError.expired) {
            _ = try await service.waitForApproval(of: worker, client: signedClient(transport))
        }
        #expect(transport.requests.count == 6)
        #expect(!keys.hasKey(tag: "tag-1"))
        #expect(try store.all().isEmpty)
    }

    @Test("Device names are trimmed and cut at 64 UTF-16 units, never inside a character")
    func names() {
        #expect(PairingService.truncatedName(String(repeating: "a", count: 70)).count == 64)
        let flags = String(repeating: "🇪🇸", count: 20) // 4 UTF-16 units each
        #expect(PairingService.truncatedName(flags) == String(repeating: "🇪🇸", count: 16))
        #expect(PairingService.truncatedName("   ") == "Device")
    }
}

@MainActor
final class Counter {
    var count = 0
}

@MainActor
@Suite("Paired Worker store")
struct PairedWorkerStoreTests {
    @Test("Saves, replaces, lists and removes, with the token")
    func roundTrip() throws {
        let storage = InMemorySecretStorage()
        let store = SecretStoragePairedWorkerStore(storage: storage)
        let a = PairedWorker(url: URL(string: "https://a.example.com")!, credential: .device(deviceID: "d", role: .read, keyTag: "t"),
                             addedAt: Date(milliseconds: 1))
        var b = PairedWorker(url: URL(string: "https://b.example.com:8443")!, credential: .adminToken, addedAt: Date(milliseconds: 2))
        try store.save(a)
        try store.save(b)
        try store.setAdminToken("tok", for: b.id)
        b.addedAt = Date(milliseconds: 3)
        try store.save(b)
        #expect(try store.all() == [a, b])
        #expect(b.host == "b.example.com:8443" && a.host == "a.example.com")
        #expect(a.role == .read && !a.canModify && b.canModify && b.role == nil)
        #expect(try store.adminToken(for: b.id) == "tok")

        try store.remove(id: b.id)
        #expect(try store.all() == [a])
        #expect(try store.adminToken(for: b.id) == nil)
        #expect(storage.values.count == 1)
    }

    @Test("Flags a Worker that needs pairing again, and shows http ports")
    func needsPairingAgain() throws {
        let store = SecretStoragePairedWorkerStore(storage: InMemorySecretStorage())
        let a = PairedWorker(url: URL(string: "http://localhost:8787")!, credential: .device(deviceID: "d", role: .admin, keyTag: "t"),
                             addedAt: Date(milliseconds: 1))
        try store.save(a)
        #expect(a.host == "localhost:8787" && !a.isKeyLost)
        try store.markNeedsPairingAgain(id: a.id)
        try store.markNeedsPairingAgain(id: UUID()) // unknown: nothing happens
        #expect(try store.all().map(\.isKeyLost) == [true])
    }

    @Test("Corrupt data is reported, not silently dropped")
    func corrupt() throws {
        let storage = InMemorySecretStorage()
        try storage.set(Data("nope".utf8), forKey: "paired-workers.v1")
        #expect(throws: SecretStorageError.corrupt) { try SecretStoragePairedWorkerStore(storage: storage).all() }
    }
}
