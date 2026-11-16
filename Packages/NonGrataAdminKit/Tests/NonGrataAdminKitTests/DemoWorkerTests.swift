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

    @Test("Bans say which device they belong to, like the Worker: an install and what its device propagated")
    func bansCarryTheirDevice() async throws {
        let c = client
        let all = try await Paginator<Ban>.collect { try await c.bans(app: "myapp", limit: 100, cursor: $0) }
        #expect(all.filter { $0.kind == .install }.allSatisfy { $0.ref == SupportCode.ref(installHash: $0.hash) })
        #expect(all.filter { $0.reason == .propagated }.allSatisfy { $0.ref != nil })
        #expect(all.filter { $0.reason == .manual && $0.kind != .install }.allSatisfy { $0.ref == nil })
        let groups = all.groupedByDevice()
        #expect(groups.count < all.count)
        let blocked = try #require(groups.first { $0.ref == demo.sampleRef() })
        #expect(blocked.kinds == [.idfv, .install, .icloud])

        let banned = try await c.ban(BanRequest(app: "myapp", kind: .install, identifier: .value("3F2504E0-4F89-11D3-9A0C-0305E82C3301")))
        let user = try await c.ban(BanRequest(app: "myapp", kind: .user, identifier: .value("u-42")))
        let newest = try await c.bans(app: "myapp", limit: 2).items
        #expect(newest.map(\.hash) == [user.hash, banned.hash])
        #expect(newest.map(\.ref) == [nil, SupportCode.ref(installHash: banned.hash)])
    }

    @Test("Unbanning a device's row empties it at once")
    func unbanGroup() async throws {
        let c = client
        let ref = try #require(demo.sampleRef())
        let before = try await Paginator<Ban>.collect { try await c.bans(app: "myapp", limit: 100, cursor: $0) }.groupedByDevice()
        let group = try #require(before.first { $0.ref == ref })
        let answer = try await c.unban(group.unbanRequest(app: "myapp"))
        #expect(answer.removed == true && answer.unbanScheduled == true)
        let after = try await Paginator<Ban>.collect { try await c.bans(app: "myapp", limit: 100, cursor: $0) }.groupedByDevice()
        #expect(after.count == before.count - 1 && !after.contains { $0.ref == ref })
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

    @Test("An unban by ref removes at once the automatic bans that device propagated, and only those")
    func unbanByRefRemovesPropagated() async throws {
        let c = client
        let ref = try #require(demo.sampleRef())
        let before = try await Paginator<Ban>.collect { try await c.bans(app: "myapp", limit: 100, cursor: $0) }
        _ = try await c.unban(UnbanRequest(app: "myapp", ref: ref))
        let after = try await Paginator<Ban>.collect { try await c.bans(app: "myapp", limit: 100, cursor: $0) }
        let gone = Set(before.map(\.hash)).subtracting(after.map(\.hash))
        #expect(!gone.isEmpty && before.filter { gone.contains($0.hash) }.allSatisfy { $0.reason == .propagated })
        #expect(after.filter { $0.reason == .manual }.count == before.filter { $0.reason == .manual }.count)
        #expect(after.contains { $0.reason == .propagated }, "the other devices keep theirs")
        _ = try await c.unban(UnbanRequest(app: "myapp", ref: ref))
        #expect(try await Paginator<Ban>.collect { try await c.bans(app: "myapp", limit: 100, cursor: $0) }.count == after.count)
    }

    @Test("Banning an install cancels its device's pending unban; other kinds and other devices do not")
    func banCancelsPendingUnban() async throws {
        let c = client
        let install = try await c.lookup(app: "myapp", kind: .install, identifier: .value("3F2504E0-4F89-11D3-9A0C-0305E82C3301"))
        let ref = try #require(SupportCode.ref(installHash: install.hash))
        #expect(try await c.pendingUnban(app: "myapp", install: .hash(install.hash)) == nil)
        _ = try await c.unban(UnbanRequest(app: "myapp", ref: ref))
        #expect(try await c.pendingUnban(app: "myapp", install: .value("3f2504e0-4f89-11d3-9a0c-0305e82c3301"))?.ref == ref)

        let other = try await c.ban(BanRequest(app: "myapp", kind: .idfv, identifier: .hash(install.hash)))
        #expect(other.unbanCancelled == nil)
        #expect(try await c.pendingUnbans(app: "myapp").contains { $0.ref == ref })

        let banned = try await c.ban(BanRequest(app: "myapp", kind: .install, identifier: .hash(install.hash)))
        #expect(banned.unbanCancelled == true)
        #expect(try await c.lookup(app: "myapp", ref: ref).unban == nil)
        #expect(try await c.pendingUnbans(app: "myapp").contains { $0.ref == ref } == false, "it leaves the waiting list")
        #expect(try await c.pendingUnban(app: "myapp", install: .hash(install.hash)) == nil)
        #expect(try await c.ban(BanRequest(app: "myapp", kind: .install, identifier: .hash(install.hash))).unbanCancelled == nil)
    }

    @Test("Answers errors like a Worker")
    func errors() async {
        let c = client
        await #expect(throws: AdminError.badRequest("app not configured")) { _ = try await c.bans(app: "nope") }
        await #expect(throws: AdminError.badRequest("invalid ref")) { _ = try await c.lookup(app: "myapp", ref: "XYZ") }
        await #expect(throws: AdminError.badRequest("invalid cursor")) { _ = try await c.log(app: "myapp", cursor: "garbage!") }
    }

    @Test("A hash sent as a value is refused, except as a user ID")
    func valueIsAHash() async throws {
        let c = client
        let hash = String(repeating: "aa11deb2", count: 8)
        await #expect(throws: AdminError.badRequest("value is a hash")) {
            _ = try await c.ban(BanRequest(app: "myapp", kind: .icloud, identifier: .value(hash)))
        }
        await #expect(throws: AdminError.badRequest("value is a hash")) {
            _ = try await c.lookup(app: "myapp", kind: .install, identifier: .value(" \(hash.uppercased())\n"))
        }
        await #expect(throws: AdminError.badRequest("value is a hash")) {
            _ = try await c.unban(.identifier(app: "myapp", kind: .idfv, .value(hash)))
        }
        #expect(try await c.ban(BanRequest(app: "myapp", kind: .icloud, identifier: .hash(hash))).hash == hash)
        #expect(try await c.ban(BanRequest(app: "myapp", kind: .user, identifier: .value(hash))).hash != hash)
    }
}
