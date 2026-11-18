// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation
import Testing
@testable import NonGrataAdminKit

@MainActor
@Suite("Ban delivery")
struct BanDeliveryTests {
    private let deviceA = "AAAA0001"
    private let deviceB = "BBBB0002"

    private func date(_ ms: Int64) -> Date { Date(milliseconds: ms) }

    private func hash(_ ref: String, _ tail: String = "0") -> String {
        (ref.lowercased() + String(repeating: tail, count: 56)).prefix(64).description
    }

    private func install(_ ref: String, _ ms: Int64) -> Ban {
        Ban(hash: hash(ref), kind: .install, reason: .manual, note: nil, createdAt: date(ms), ref: ref)
    }

    private func automatic(_ ref: String?, _ kind: IdentifierKind, _ ms: Int64) -> Ban {
        Ban(hash: hash(ref ?? "cccc0003", kind.rawValue.prefix(1).description), kind: kind, reason: .propagated,
            note: nil, createdAt: date(ms), ref: ref)
    }

    private func blocked(_ ref: String, _ ms: Int64, blocked: Bool = true) -> Check {
        Check(ref: ref, blocked: blocked, matched: blocked, bit0: nil, intent: "launch", createdAt: date(ms))
    }

    private func page(_ checks: [(ref: String, ms: Int64)], next: String? = nil) -> FakeTransport.Reply {
        let items = checks.map { #"{"ref":"\#($0.ref)","blocked":1,"matched":1,"bit0":null,"intent":"launch","created_at":\#($0.ms)}"# }
        let cursor = next.map { "\"\($0)\"" } ?? "null"
        return .status(200, #"{"app":"myapp","items":[\#(items.joined(separator: ","))],"next_cursor":\#(cursor)}"#)
    }

    private func client(_ transport: any HTTPTransport) -> AdminClient {
        AdminClient(baseURL: URL(string: "https://w.example.com")!, transport: transport, authenticator: NoAuthenticator())
    }

    @Test("The bans alone settle a row with an automatic ban, and one that names no device")
    func settled() {
        let user = Ban(hash: hash("dddd0004"), kind: .user, reason: .manual, note: nil, createdAt: date(700))
        let groups = [automatic(deviceA, .icloud, 1_900), automatic(deviceA, .idfv, 1_500), install(deviceA, 1_000),
                      user, automatic(nil, .idfv, 300), install(deviceB, 200)].groupedByDevice()
        #expect(groups.map(\.settledDelivery) == [.applied(at: date(1_500)), .noDevice, .applied(at: date(300)), nil])
        #expect(groups.map(\.bannedSince) == [date(1_000), date(700), date(300), date(200)])
        // Nothing but the bans is needed for those three.
        let deliveries = groups.deliveries(blocked: [], coveredSince: date(0))
        #expect(deliveries[deviceA] == .applied(at: date(1_500)))
        #expect(deliveries[user.hash] == .noDevice)
        #expect(deliveries[deviceB] == .pending)
    }

    @Test("A blocked check of that device since the ban applies it; the oldest one tells when")
    func byChecks() {
        let groups = [install(deviceA, 1_000)].groupedByDevice()
        let checks = [blocked(deviceA, 1_800), blocked(deviceA, 1_500), blocked(deviceA, 900)]
        #expect(groups.deliveries(blocked: checks, coveredSince: date(0))[deviceA] == .applied(at: date(1_500)))
        #expect(groups.deliveries(blocked: [blocked(deviceA, 1_000)], coveredSince: date(0))[deviceA] == .applied(at: date(1_000)),
                "the same millisecond counts, like the Worker's since")
    }

    @Test("A check from before the ban, of another device or let in proves nothing")
    func notProof() {
        let groups = [install(deviceA, 1_000)].groupedByDevice()
        let checks = [blocked(deviceB, 1_500), blocked(deviceA, 1_400, blocked: false), blocked(deviceA, 900)]
        #expect(groups.deliveries(blocked: checks, coveredSince: date(1_000))[deviceA] == .pending)
        #expect(groups.deliveries(blocked: checks, coveredSince: date(1_001))[deviceA] == .unknown,
                "the checks read do not go back to the ban")
    }

    @Test("Rows the bans settle cost no request")
    func noRequest() async throws {
        let transport = FakeTransport()
        let groups = [automatic(deviceA, .idfv, 1_500), install(deviceA, 1_000)].groupedByDevice()
        let deliveries = try await client(transport).banDeliveries(app: "myapp", groups: groups, now: date(5_000))
        #expect(deliveries == [deviceA: .applied(at: date(1_500))])
        #expect(transport.requests.isEmpty)
    }

    @Test("One request for every open row: the blocked checks since the oldest of their bans")
    func oneRequest() async throws {
        let transport = FakeTransport(page([(deviceA, 2_500)]))
        let groups = [install(deviceB, 2_000), automatic(deviceA, .idfv, 900), install(deviceA, 1_000)].groupedByDevice()
            + [install("EEEE0005", 800)].groupedByDevice()
        let deliveries = try await client(transport).banDeliveries(app: "myapp", groups: groups, now: date(5_000))
        #expect(transport.requests.count == 1)
        let query = try #require(transport.requests.first?.queryItems)
        #expect(query == ["app": "myapp", "blocked": "1", "since": "800", "limit": "100"])
        #expect(deliveries[deviceB] == .pending)
        #expect(deliveries["EEEE0005"] == .pending)
        #expect(deliveries[deviceA] == .applied(at: date(900)), "its automatic ban already said so")
    }

    @Test("A ban older than the checks the Worker keeps is unknown unless a blocked check remains")
    func olderThanRetention() async throws {
        let transport = FakeTransport(page([(deviceA, 9_000)]))
        let groups = [install(deviceA, 100), install(deviceB, 200), install("EEEE0005", 8_500)].groupedByDevice()
        let deliveries = try await client(transport).banDeliveries(app: "myapp", groups: groups, now: date(10_000), retention: 2)
        #expect(transport.requests.first?.queryItems["since"] == "8000")
        #expect(deliveries == [deviceA: .applied(at: date(9_000)), deviceB: .unknown, "EEEE0005": .pending])
    }

    @Test("Too many checks to read: only the bans newer than the last one read can be pending")
    func cutShort() async throws {
        let transport = FakeTransport(page([(deviceA, 3_000)], next: "c1"), page([(deviceA, 2_000)], next: "c2"))
        let groups = [install(deviceB, 2_500), install("EEEE0005", 1_000)].groupedByDevice()
        let deliveries = try await client(transport).banDeliveries(app: "myapp", groups: groups, now: date(5_000), maxPages: 2)
        #expect(transport.requests.map { $0.queryItems["cursor"] } == [nil, "c1"])
        #expect(deliveries == [deviceB: .pending, "EEEE0005": .unknown])
    }

    @Test("A failed request is the caller's to handle")
    func failure() async {
        let transport = FakeTransport(.status(500, ""))
        let groups = [install(deviceA, 1_000)].groupedByDevice()
        await #expect(throws: AdminError.self) {
            _ = try await client(transport).banDeliveries(app: "myapp", groups: groups, now: date(5_000))
        }
    }

    @Test("The sample data has rows applied, pending, unknown and without a device")
    func sampleData() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let demo = DemoWorker(now: { now })
        let c = client(demo)
        let groups = try await Paginator<Ban>.collect { try await c.bans(app: "myapp", limit: 100, cursor: $0) }.groupedByDevice()
        let before = demo.requests.count
        let deliveries = try await c.banDeliveries(app: "myapp", groups: groups, now: now)
        #expect(demo.requests.count == before + 1)
        #expect(deliveries.count == groups.count)

        let sample = try #require(groups.first { $0.ref == demo.sampleRef() })
        #expect(deliveries[sample.id] == sample.settledDelivery && sample.settledDelivery != nil)
        let alone = groups.filter { $0.isDevice && $0.settledDelivery == nil }
        #expect(alone.first.map { deliveries[$0.id] } == .pending, "banned a day ago, not back yet")
        #expect(alone.last.map { deliveries[$0.id] } == .unknown, "banned more than 30 days ago")
        #expect(groups.filter { !$0.isDevice }.allSatisfy { deliveries[$0.id] == .noDevice })
    }

    @Test("In the sample data, a device banned again is applied by its blocked checks since then")
    func sampleDataByChecks() async throws {
        let clock = Clock(Date(timeIntervalSince1970: 1_800_000_000))
        let demo = DemoWorker(now: { clock.now })
        let c = client(demo)
        let ref = try #require(demo.sampleRef())
        let all = try await Paginator<Ban>.collect { try await c.bans(app: "myapp", limit: 100, cursor: $0) }
        let group = try #require(all.groupedByDevice().first { $0.ref == ref })
        let hash = try #require(group.bans.first { $0.kind == .install }?.hash)
        // Unbanned (its automatic bans go), then banned two days back: its checks since are there.
        _ = try await c.unban(group.unbanRequest(app: "myapp"))
        let end = clock.now
        clock.now = end.addingTimeInterval(-2 * 86_400)
        _ = try await c.ban(BanRequest(app: "myapp", kind: .install, identifier: .hash(hash)))
        clock.now = end

        let again = try await c.bans(app: "myapp", limit: 100).items.groupedByDevice()
        let banned = try #require(again.first { $0.ref == ref })
        #expect(banned.settledDelivery == nil)
        let since = try await c.checks(app: "myapp", ref: ref, blocked: true, since: banned.bannedSince, limit: 100).items
        let delivery = try await c.banDeliveries(app: "myapp", groups: [banned], now: end)[ref]
        #expect(!since.isEmpty && delivery == .applied(at: since[since.count - 1].createdAt))
    }
}

/// A time a test moves by hand.
@MainActor
private final class Clock {
    var now: Date
    init(_ now: Date) { self.now = now }
}
