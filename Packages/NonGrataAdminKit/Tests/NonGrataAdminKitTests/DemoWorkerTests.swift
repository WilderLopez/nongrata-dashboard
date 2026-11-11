// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation
import Testing
@testable import NonGrataAdminKit

@MainActor
@Suite("Demo Worker")
struct DemoWorkerTests {
    let demo = DemoWorker(now: { Date(timeIntervalSince1970: 1_800_000_000) })
    var client: AdminClient { AdminClient(baseURL: DemoWorker.url, transport: demo, authenticator: NoAuthenticator()) }

    @Test("Pages through every ban with the cursor")
    func pagesBans() async throws {
        let c = client
        let all = try await Paginator<Ban>.collect { try await c.bans(app: "myapp", limit: 40, cursor: $0) }
        #expect(all.count == 137)
        #expect(Set(all.map(\.hash)).count == 137)
        #expect(zip(all, all.dropFirst()).allSatisfy { $0.createdAt >= $1.createdAt })
        let manualIdfv = try await c.bans(app: "myapp", kind: .idfv, reason: .manual)
        #expect(manualIdfv.items.allSatisfy { $0.kind == .idfv && $0.reason == .manual })
    }

    @Test("Ban, look up and unban round trip")
    func banLookupUnban() async throws {
        let c = client
        let banned = try await c.ban(BanRequest(app: "myapp", kind: .user, identifier: .value("u-42"), note: "test"))
        let found = try await c.lookup(app: "myapp", kind: .user, identifier: .value("u-42"))
        #expect(found.banned?.hash == banned.hash && found.banned?.note == "test")
        let unbanned = try await c.unban(UnbanRequest(app: "myapp", kind: .user, identifier: .hash(banned.hash)))
        #expect(unbanned.removed == true)
        let log = try await c.log(app: "myapp", limit: 2)
        #expect(log.items.map(\.action) == [.unban, .ban])
    }

    @Test("Lookup by ref, checks filters, apps, devices and revoke")
    func inspection() async throws {
        let c = client
        let ref = try #require(demo.sampleRef())
        let lookup = try await c.lookup(app: "myapp", ref: ref.lowercased())
        #expect(lookup.ref == ref && !lookup.checks.isEmpty && lookup.checks.count <= 20)
        let blocked = try await c.checks(app: "myapp", blocked: true, limit: 100)
        #expect(!blocked.items.isEmpty && blocked.items.allSatisfy(\.blocked))
        #expect(try await c.apps().map(\.app) == ["myapp", "myapp_beta"])
        let first = try await c.revoke(deviceID: "dev-ipad-2")
        let again = try await c.revoke(deviceID: "dev-ipad-2")
        #expect(first == again, "idempotent: the original revoked_at")
        #expect(try await c.devices().first { $0.deviceID == "dev-ipad-2" }?.isRevoked == true)
        let events = try await c.deviceEvents()
        #expect(events.app == nil && events.items.first?.action == .revoke && events.items.first?.deviceID == "dev-ipad-2")
        #expect(events.items.filter { $0.action == .revoke }.count == 2)
        await #expect(throws: AdminError.notFound) { try await c.revoke(deviceID: "nope") }
        #expect(try await c.me().status == .active)
    }

    @Test("A device unbanned by ref stays pending until it checks in")
    func pendingUnbans() async throws {
        let c = client
        let seeded = try await c.pendingUnbans(app: "myapp")
        #expect(seeded.count == 1)
        _ = try await c.unban(UnbanRequest(app: "myapp", ref: "7f3a9c21"))
        _ = try await c.unban(UnbanRequest(app: "myapp", kind: .idfv, identifier: .value("E621E1F8")))
        let pending = try await c.pendingUnbans(app: "myapp")
        #expect(pending.map(\.ref) == ["7F3A9C21"] + seeded.map(\.ref))
        #expect(try await c.pendingUnbans(app: "myapp_beta").count == 1)
    }

    @Test("Answers errors like a Worker")
    func errors() async {
        let c = client
        await #expect(throws: AdminError.badRequest("app not configured")) { _ = try await c.bans(app: "nope") }
        await #expect(throws: AdminError.badRequest("invalid ref")) { _ = try await c.lookup(app: "myapp", ref: "XYZ") }
        await #expect(throws: AdminError.badRequest("invalid cursor")) { _ = try await c.log(app: "myapp", cursor: "garbage!") }
    }
}
