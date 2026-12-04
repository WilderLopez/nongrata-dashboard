// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation
import Testing
@testable import NonGrataAdminKit

@MainActor
@Suite("Admin client")
struct AdminClientTests {
    let base = URL(string: "https://nongrata-myapp.example.workers.dev")!

    private func client(_ transport: FakeTransport) -> AdminClient {
        AdminClient(baseURL: base, transport: transport, authenticator: NoAuthenticator())
    }

    // MARK: Requests

    @Test("Listing query: filters, limit clamped, cursor passed back, values strictly encoded")
    func listingQuery() async throws {
        let transport = FakeTransport(.status(200, #"{"app":"myapp","items":[],"next_cursor":null}"#))
        _ = try await client(transport).checks(app: "myapp", ref: "7F3A9C21", blocked: true,
                                               since: Date(milliseconds: 1_762_704_000_000), limit: 500, cursor: "a+b/c=")
        let request = try #require(transport.requests.first)
        #expect(request.method == .get)
        #expect(request.url.path() == "/v1/admin/checks")
        #expect(request.url.query(percentEncoded: true) ==
            "app=myapp&ref=7F3A9C21&blocked=1&since=1762704000000&limit=100&cursor=a%2Bb%2Fc%3D")
        #expect(request.body == nil)
        #expect(request.header("Accept") == "application/json")
    }

    @Test("Ban posts sorted JSON with the value, and the note only when there is one")
    func banBody() async throws {
        let transport = FakeTransport(
            .status(200, #"{"app":"myapp","kind":"idfv","hash":"9d2c5f8a1b4e7d0c3f6a9b2e5d8c1f4a7b0e3d6c9f2a5b8e1d4c7f0a3b6e9d2c"}"#),
            .status(200, #"{"app":"myapp","kind":"icloud","hash":"3f0c2a6d8e1b4c7f9a2d5e8b1c4f7a0d3e6b9c2f5a8d1e4b7c0f3a6d9e2b5c8f"}"#)
        )
        let c = client(transport)
        let response = try await c.ban(BanRequest(app: "myapp", kind: .idfv, identifier: .value("E621E1F8-C36C-495A-93FC-0C247A3E6E5F"), note: "spam"))
        #expect(response.hash.hasPrefix("9d2c"))
        #expect(String(data: transport.requests[0].body!, encoding: .utf8) ==
            #"{"app":"myapp","kind":"idfv","note":"spam","value":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F"}"#)
        #expect(transport.requests[0].header("Content-Type") == "application/json")

        _ = try await c.ban(BanRequest(app: "myapp", kind: .icloud, identifier: .hash(String(repeating: "a", count: 64)), note: ""))
        #expect(transport.requests[1].bodyJSON?.keys.sorted() == ["app", "hash", "kind"])
    }

    @Test("Unban by ref, by hash, or both")
    func unbanBodies() async throws {
        let transport = FakeTransport(
            .status(200, #"{"app":"myapp","ref":"7F3A9C21","unban_scheduled":true}"#),
            .status(200, #"{"app":"myapp","hash":"aa","removed":false,"ref":"7F3A9C21","unban_scheduled":true}"#)
        )
        let c = client(transport)
        let byRef = try await c.unban(UnbanRequest(app: "myapp", ref: "7F3A9C21"))
        #expect(byRef.unbanScheduled == true && byRef.removed == nil)
        #expect(transport.requests[0].bodyJSON?.keys.sorted() == ["app", "ref"])

        let both = try await c.unban(UnbanRequest(app: "myapp", ref: "7F3A9C21", kind: .user, identifier: .value("u-1")))
        #expect(both.removed == false)
        #expect(transport.requests[1].bodyJSON?.keys.sorted() == ["app", "kind", "ref", "value"])
    }

    @Test("Mutations ask for a fresh authentication, reads do not")
    func keyUses() async throws {
        let store = SoftwareKeyStore()
        _ = try store.createKey(tag: "k")
        let transport = FakeTransport(
            .status(200, #"{"app":"a","items":[],"next_cursor":null}"#),
            .status(200, #"{"app":"a","ref":"7F3A9C21","unban_scheduled":true}"#),
            .status(200, #"{"device_id":"dev/1","revoked_at":1762790400000}"#)
        )
        let c = AdminClient(baseURL: base, transport: transport,
                            authenticator: DeviceSignatureAuthenticator(deviceID: "d", keyTag: "k", keyStore: store))
        _ = try await c.log(app: "a")
        _ = try await c.unban(UnbanRequest(app: "a", ref: "7F3A9C21"))
        let revoked = try await c.revoke(deviceID: "dev/1")
        #expect(revoked == RevokeResult(deviceID: "dev/1", revokedAt: Date(milliseconds: 1_762_790_400_000)))
        #expect(store.signatures.map(\.use) == [.read, .mutation, .mutation])
        #expect(transport.requests[2].url.absoluteString == "https://nongrata-myapp.example.workers.dev/v1/admin/devices/dev%2F1/revoke")
        #expect(transport.requests[2].body == nil)
    }

    // MARK: Responses

    @Test("Decodes the examples of admin-api.yaml")
    func decodesSpecExamples() async throws {
        let transport = FakeTransport(
            .status(200, """
                {"app":"myapp","items":[{"ref":"7F3A9C21","blocked":1,"matched":0,"bit0":1,"intent":"launch","created_at":1762786800000},
                {"ref":"0B4E6D12","blocked":1,"matched":1,"bit0":null,"intent":"signup","platform":"android","created_at":1762786200000}],
                "next_cursor":"MTc2Mjc4NjIwMDAwMC40Mg"}
                """),
            .status(200, """
                {"app":"myapp","ref":"7F3A9C21","unban":{"created_at":1762790400000,"consumed_at":null},
                 "checks":[{"blocked":1,"matched":1,"bit0":1,"intent":"launch","created_at":1762786800000}]}
                """),
            .status(200, #"{"app":"myapp","hash":"\#(String(repeating: "b", count: 64))","banned":null}"#),
            .status(200, """
                {"app":"myapp","items":[{"action":"unban","kind":null,"hash":null,"ref":"7F3A9C21","note":null,"device_id":null,
                "actor":"device:7sKpQ2mN4vX8yL1zR6tBcA","created_at":1762790400000},
                {"action":"ban","kind":"idfv","hash":"\(String(repeating: "9", count: 64))","ref":null,"note":"spam","device_id":null,"actor":null,"created_at":1762700000000},
                {"action":"rename","kind":null,"hash":null,"ref":null,"note":null,"created_at":2}],"next_cursor":null}
                """),
            .status(200, """
                {"app":null,"items":[{"action":"revoke","kind":null,"hash":null,"ref":null,"note":null,"device_id":"7sKpQ2mN4vX8yL1zR6tBcA",
                "actor":"token","created_at":1762791000000},{"action":"pair","kind":null,"hash":null,"ref":null,"note":"Ana's iPhone",
                "device_id":"7sKpQ2mN4vX8yL1zR6tBcA","actor":"token","created_at":1762786000000}],"next_cursor":"Yz"}
                """)
        )
        let c = client(transport)
        let checks = try await c.checks(app: "myapp")
        #expect(checks.items.count == 2)
        #expect(checks.items[0].bit0 == true && checks.items[1].bit0 == nil)
        // A row older than the Worker's migration 0006 has no platform.
        #expect(checks.items[0].platform == nil && checks.items[1].platform == "android")
        #expect(checks.items[0].createdAt == Date(milliseconds: 1_762_786_800_000))
        #expect(checks.nextCursor == "MTc2Mjc4NjIwMDAwMC40Mg")

        let byRef = try await c.lookup(app: "myapp", ref: "7F3A9C21")
        #expect(byRef.unban?.consumedAt == nil && byRef.checks.first?.ref == nil)

        let byHash = try await c.lookup(app: "myapp", kind: .icloud, identifier: .hash(String(repeating: "b", count: 64)))
        #expect(byHash.banned == nil)
        #expect(transport.requests[2].queryItems["hash"]?.count == 64)

        let log = try await c.log(app: "myapp")
        #expect(log.items.map(\.action) == [.unban, .ban, .other("rename")])
        #expect(log.items[0].actorDeviceID == "7sKpQ2mN4vX8yL1zR6tBcA" && log.items[1].actor == nil)

        let events = try await c.deviceEvents(limit: 20)
        #expect(events.app == nil && events.nextCursor == "Yz")
        #expect(events.items.map(\.action) == [.revoke, .pair])
        #expect(events.items[1].note == "Ana's iPhone" && events.items[1].deviceID == "7sKpQ2mN4vX8yL1zR6tBcA")
        #expect(transport.requests[4].url.query(percentEncoded: true) == "limit=20")
        #expect(transport.requests[4].url.path() == "/v1/admin/log")
    }

    @Test("Revoking an unknown device is not found")
    func revokeUnknown() async {
        let transport = FakeTransport(.status(404, #"{"error":"not_found"}"#))
        await #expect(throws: AdminError.notFound) { try await client(transport).revoke(deviceID: "nope") }
    }

    @Test("Decodes the device routes of DEVICE-PAIRING.md")
    func decodesDeviceRoutes() async throws {
        let transport = FakeTransport(
            .status(200, #"{"device_id":"7sK","name":"iPhone","platform":"ios","role":"admin","status":"pending","created_at":5}"#),
            .status(200, #"{"apps":[{"app":"myapp","enforce":true,"devicecheck":false}]}"#),
            .status(200, """
                {"devices":[{"device_id":"a","name":"Mac","platform":"macos","role":"read","status":"active","created_at":1,
                "last_used_at":null,"revoked_at":9},{"device_id":"b","name":"?","platform":"visionos","role":"admin",
                "status":"active","created_at":1,"last_used_at":3,"revoked_at":null}]}
                """)
        )
        let c = client(transport)
        let me = try await c.me()
        #expect(me.status == .pending && me.role == .admin)
        #expect(try await c.apps() == [AppSummary(app: "myapp", enforce: true, devicecheck: false)])
        let devices = try await c.devices()
        #expect(devices[0].isRevoked && devices[0].lastUsedAt == nil)
        #expect(devices[1].platform == .other && !devices[1].isRevoked)
    }

    @Test("Decodes a user's devices and a device's users, and tells them from a Worker that has neither")
    func linkedUsersAndDevices() async throws {
        let install = String(repeating: "a1", count: 32)
        let user = String(repeating: "9f", count: 32)
        let transport = FakeTransport(
            .status(200, """
                {"app":"myapp","hash":"\(user)","banned":null,"devices":[
                {"ref":"A1B2C3D4","install_hash":"\(install)","first_seen":1794000000000,"last_seen":1794943390138,"blocked":0},
                {"ref":"B1B2C3D4","install_hash":"\(install)","first_seen":1,"last_seen":2,"blocked":1},
                {"ref":"C1B2C3D4","install_hash":"\(install)","first_seen":1,"last_seen":2,"blocked":null}],"devices_more":true}
                """),
            .status(200, #"{"app":"myapp","hash":"\#(user)","banned":null,"devices":[],"devices_more":false}"#),
            .status(200, #"{"app":"myapp","hash":"\#(user)","banned":null}"#),
            .status(200, """
                {"app":"myapp","ref":"A1B2C3D4","unban":null,"checks":[],"users":[
                {"hash":"\(user)","first_seen":1794000000000,"last_seen":1794943390138,"banned":1}],"users_more":false}
                """),
            .status(200, #"{"app":"myapp","ref":"A1B2C3D4","unban":null,"checks":[]}"#),
            .status(200, #"{"apps":[{"app":"a","enforce":true,"devicecheck":true,"link_users":true},{"app":"b","enforce":true,"devicecheck":true,"link_users":false},{"app":"c","enforce":true,"devicecheck":true}]}"#)
        )
        let c = client(transport)
        let seen = try await c.lookup(app: "myapp", kind: .user, identifier: .value("u-42"))
        #expect(seen.devices?.map(\.blocked) == [false, true, nil] && seen.devicesMore == true)
        #expect(seen.devices?.first == LinkedDevice(ref: "A1B2C3D4", installHash: install, firstSeen: Date(milliseconds: 1_794_000_000_000),
                                                    lastSeen: Date(milliseconds: 1_794_943_390_138), blocked: false))
        #expect(seen.isKnownUser)
        let none = try await c.lookup(app: "myapp", kind: .user, identifier: .value("u-43"))
        #expect(none.devices == [] && none.devicesMore == false && !none.isKnownUser, "supported, none seen")
        let unsupported = try await c.lookup(app: "myapp", kind: .user, identifier: .value("u-44"))
        #expect(unsupported.devices == nil && unsupported.devicesMore == nil && !unsupported.isKnownUser)

        let device = try await c.lookup(app: "myapp", ref: "A1B2C3D4")
        #expect(device.users == [LinkedUser(hash: user, firstSeen: Date(milliseconds: 1_794_000_000_000),
                                            lastSeen: Date(milliseconds: 1_794_943_390_138), banned: true)])
        #expect(device.usersMore == false)
        #expect(try await c.lookup(app: "myapp", ref: "A1B2C3D4").users == nil)
        #expect(try await c.apps().map(\.linkUsers) == [true, false, nil])
    }

    @Test("A 200 that does not match the contract is an invalid response")
    func invalidResponse() async {
        let transport = FakeTransport(.status(200, #"{"app":"myapp","items":[{"blocked":2}],"next_cursor":null}"#))
        await #expect(throws: AdminError.invalidResponse) { _ = try await client(transport).checks(app: "myapp") }
    }

    // MARK: Errors

    @Test("Error mapping", arguments: [
        (400, #"{"error":"app not configured"}"#, AdminError.badRequest("app not configured")),
        (400, #"{"error":"invalid pairing"}"#, .invalidPairing),
        (400, "", .badRequest("bad request")),
        (401, #"{"error":"unauthorized"}"#, .unauthorized),
        (401, #"{"error":"unauthorized","reason":"clock","server_time":1762790400000}"#,
         .clockSkew(serverTime: Date(milliseconds: 1_762_790_400_000))),
        (401, #"{"error":"unauthorized","reason":"clock"}"#, .unauthorized),
        (401, #"{"error":"unauthorized","reason":"other","server_time":1}"#, .unauthorized),
        (403, #"{"error":"forbidden"}"#, .forbidden),
        (404, #"{"error":"not_found"}"#, .notFound),
        (429, #"{"error":"rate_limited"}"#, .rateLimited),
        (400, #"{"error":"invalid name"}"#, .badRequest("invalid name")),
        (400, #"{"error":"ambiguous credentials"}"#, .badRequest("ambiguous credentials")),
        (500, "upstream exploded", .server(status: 500, message: nil)),
        (503, #"{"error":"d1 unavailable"}"#, .server(status: 503, message: "d1 unavailable")),
        (418, #"{"error":"teapot"}"#, .unexpectedStatus(418, message: "teapot")),
    ])
    func errorMapping(status: Int, body: String, expected: AdminError) async {
        let transport = FakeTransport(.status(status, body))
        await #expect(throws: expected) { _ = try await client(transport).bans(app: "myapp") }
    }

    @Test("Transport failures and cancellation")
    func transportFailures() async {
        let offline = FakeTransport(.failure(URLError(.notConnectedToInternet)))
        await #expect(throws: AdminError.self) { _ = try await client(offline).apps() }
        let cancelled = FakeTransport(.failure(URLError(.cancelled)))
        await #expect(throws: CancellationError.self) { _ = try await client(cancelled).apps() }
        #expect(AdminError.transport("x").isRetryable && !AdminError.unauthorized.isRetryable)
    }

    @Test("Pending unbans: newest unban of each ref, only those not consumed, at most maxDevices lookups")
    func pendingUnbans() async throws {
        let log = #"""
        {"app":"myapp","next_cursor":null,"items":[
         {"action":"unban","kind":null,"hash":null,"ref":"AAAAAAAA","note":null,"device_id":null,"actor":"token","created_at":5000},
         {"action":"ban","kind":"idfv","hash":"aa","ref":null,"note":null,"device_id":null,"actor":"token","created_at":4000},
         {"action":"unban","kind":"idfv","hash":"bb","ref":null,"note":null,"device_id":null,"actor":"token","created_at":3500},
         {"action":"unban","kind":null,"hash":null,"ref":"BBBBBBBB","note":null,"device_id":null,"actor":"token","created_at":3000},
         {"action":"unban","kind":null,"hash":null,"ref":"AAAAAAAA","note":null,"device_id":null,"actor":"token","created_at":2000},
         {"action":"unban","kind":null,"hash":null,"ref":"CCCCCCCC","note":null,"device_id":null,"actor":"token","created_at":1000}
        ]}
        """#
        let transport = FakeTransport(
            .status(200, log),
            .status(200, #"{"app":"myapp","ref":"AAAAAAAA","unban":{"created_at":5000,"consumed_at":null},"checks":[]}"#),
            .status(200, #"{"app":"myapp","ref":"BBBBBBBB","unban":{"created_at":3000,"consumed_at":3100},"checks":[]}"#)
        )
        let pending = try await client(transport).pendingUnbans(app: "myapp", logLimit: 30, maxDevices: 2)
        #expect(pending == [PendingUnban(ref: "AAAAAAAA", scheduledAt: Date(milliseconds: 5000))])
        #expect(transport.requests.count == 3, "CCCCCCCC is past maxDevices")
        #expect(transport.requests[0].url.query(percentEncoded: true) == "app=myapp&limit=30")
        #expect(transport.requests[2].url.query(percentEncoded: true) == "app=myapp&ref=BBBBBBBB")
    }
}
