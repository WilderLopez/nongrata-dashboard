// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation
import Testing
@testable import NonGrataAdminKit

@MainActor
@Suite("Keyset pagination")
struct PaginatorTests {
    private func ban(_ i: Int) -> String {
        #"{"hash":"\#(String(format: "%064x", i))","kind":"idfv","reason":"manual","note":null,"created_at":\#(1000 - i)}"#
    }

    private func page(_ range: Range<Int>, next: String?) -> FakeTransport.Reply {
        let cursor = next.map { "\"\($0)\"" } ?? "null"
        return .status(200, #"{"app":"myapp","items":[\#(range.map(ban).joined(separator: ","))],"next_cursor":\#(cursor)}"#)
    }

    private func client(_ transport: FakeTransport) -> AdminClient {
        AdminClient(baseURL: URL(string: "https://w.example.com")!, transport: transport, authenticator: NoAuthenticator())
    }

    @Test("Follows next_cursor until it is null")
    func followsCursor() async {
        let transport = FakeTransport(page(0..<3, next: "c1"), page(3..<6, next: "c2"), page(6..<7, next: nil))
        let c = client(transport)
        let paginator = Paginator<Ban> { try await c.bans(app: "myapp", limit: 3, cursor: $0) }
        await paginator.loadNext()
        #expect(paginator.items.count == 3 && paginator.hasMore)
        await paginator.loadNext()
        await paginator.loadNext()
        #expect(paginator.items.count == 7 && !paginator.hasMore && paginator.pagesLoaded == 3)
        await paginator.loadNext() // no request after the last page
        #expect(transport.requests.map { $0.queryItems["cursor"] } == [nil, "c1", "c2"])
    }

    @Test("Ignores a second load while one is in flight")
    func noDoubleLoad() async {
        let transport = FakeTransport(page(0..<3, next: "c1"), page(3..<6, next: nil))
        let gate = Gate()
        transport.nextGate = gate
        let c = client(transport)
        let paginator = Paginator<Ban> { try await c.bans(app: "myapp", cursor: $0) }
        let first = Task { await paginator.loadNext() }
        await settle { paginator.isLoading }
        await paginator.loadNext()
        #expect(transport.requests.count == 1)
        gate.open()
        await first.value
        #expect(paginator.items.count == 3 && !paginator.isLoading)
    }

    @Test("A reload drops the page of the old filter that arrives late")
    func reloadDropsStalePage() async {
        let transport = FakeTransport(page(0..<3, next: "old"), page(10..<12, next: nil))
        let gate = Gate()
        transport.nextGate = gate
        let c = client(transport)
        let paginator = Paginator<Ban> { try await c.bans(app: "myapp", cursor: $0) }
        let stale = Task { await paginator.loadNext() }
        await settle { transport.requests.count == 1 }
        await paginator.reload { try await c.bans(app: "myapp", kind: .icloud, cursor: $0) }
        gate.open()
        await stale.value
        #expect(paginator.items.map(\.createdAt.milliseconds) == [990, 989])
        #expect(!paginator.hasMore)
        #expect(transport.requests[1].queryItems["kind"] == "icloud")
    }

    @Test("Keeps the error and retries the same cursor")
    func errorThenRetry() async {
        let transport = FakeTransport(page(0..<2, next: "c1"), .status(503, #"{"error":"busy"}"#), page(2..<3, next: nil))
        let c = client(transport)
        let paginator = Paginator<Ban> { try await c.bans(app: "myapp", cursor: $0) }
        await paginator.loadNext()
        await paginator.loadNext()
        #expect(paginator.lastError as? AdminError == .server(status: 503, message: "busy"))
        #expect(paginator.hasMore)
        await paginator.loadNext()
        #expect(paginator.lastError == nil && paginator.items.count == 3)
        #expect(transport.requests.map { $0.queryItems["cursor"] } == [nil, "c1", "c1"])
    }

    @Test("Stops if the Worker hands back the same cursor")
    func repeatedCursor() async {
        let transport = FakeTransport(page(0..<2, next: "c1"), page(2..<4, next: "c1"))
        let c = client(transport)
        let paginator = Paginator<Ban> { try await c.bans(app: "myapp", cursor: $0) }
        await paginator.loadNext()
        await paginator.loadNext()
        #expect(!paginator.hasMore)
    }

    @Test("Loads more only near the end of the list")
    func loadMoreIfNeeded() async {
        let transport = FakeTransport(page(0..<10, next: "c1"), page(10..<12, next: nil))
        let c = client(transport)
        let paginator = Paginator<Ban> { try await c.bans(app: "myapp", cursor: $0) }
        await paginator.loadNext()
        await paginator.loadMoreIfNeeded(after: paginator.items[2])
        #expect(transport.requests.count == 1)
        await paginator.loadMoreIfNeeded(after: paginator.items[6])
        #expect(paginator.items.count == 12)
    }

    @Test("A listing already loaded keeps its pages; another key, or reload, starts over")
    func loadKeepsPages() async {
        let transport = FakeTransport(page(0..<3, next: "c1"), page(3..<6, next: nil), page(10..<12, next: nil), page(20..<21, next: nil))
        let c = client(transport)
        let paginator = Paginator<Ban> { _ in Page(app: "", items: [], nextCursor: nil) }
        #expect(!paginator.isKnownEmpty, "nothing was asked yet")
        await paginator.load("myapp#0") { try await c.bans(app: "myapp", cursor: $0) }
        await paginator.loadNext()
        await paginator.load("myapp#0") { try await c.bans(app: "myapp", cursor: $0) }
        #expect(paginator.items.count == 6 && transport.requests.count == 2, "the screen came back: nothing is asked")
        await paginator.load("myapp#1") { try await c.bans(app: "myapp", cursor: $0) }
        #expect(paginator.items.count == 2 && transport.requests.count == 3)
        await paginator.reload()
        #expect(paginator.items.count == 1 && transport.requests.count == 4)
    }

    @Test("A cancelled load is not an error, and its listing is asked again")
    func cancelledLoad() async {
        let transport = FakeTransport(.failure(CancellationError()), page(0..<2, next: nil))
        let c = client(transport)
        let paginator = Paginator<Ban> { _ in Page(app: "", items: [], nextCursor: nil) }
        await paginator.load("myapp") { try await c.bans(app: "myapp", cursor: $0) }
        #expect(paginator.lastError == nil && !paginator.isLoading && paginator.hasMore && !paginator.isKnownEmpty)
        await paginator.load("myapp") { try await c.bans(app: "myapp", cursor: $0) }
        #expect(paginator.items.count == 2 && transport.requests.count == 2)
    }

    @Test("Known empty only once a page came with nothing")
    func knownEmpty() async {
        let transport = FakeTransport(.status(503, ""), page(0..<0, next: nil))
        let c = client(transport)
        let paginator = Paginator<Ban> { try await c.bans(app: "myapp", cursor: $0) }
        await paginator.loadNext()
        #expect(!paginator.isKnownEmpty, "a failure is not an empty list")
        await paginator.loadNext()
        #expect(paginator.isKnownEmpty)
    }

    @Test("collect gathers every page")
    func collect() async throws {
        let transport = FakeTransport(page(0..<2, next: "c1"), page(2..<3, next: nil))
        let c = client(transport)
        let all = try await Paginator<Ban>.collect { try await c.bans(app: "myapp", cursor: $0) }
        #expect(all.count == 3)
    }
}
