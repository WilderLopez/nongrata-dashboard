// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation

/// A client for one Worker's admin API. Every request goes through the injected transport and
/// authenticator, so tests and demo mode never open a network connection.
@MainActor
public final class AdminClient {
    /// The Worker's origin.
    public let baseURL: URL
    private let transport: any HTTPTransport
    private let authenticator: any RequestAuthenticator

    public init(baseURL: URL, transport: any HTTPTransport, authenticator: any RequestAuthenticator) {
        self.baseURL = baseURL
        self.transport = transport
        self.authenticator = authenticator
    }

    // MARK: - Device routes (DEVICE-PAIRING.md, draft)

    /// The calling device. A pending device may call only this, to learn when it is approved.
    public func me() async throws -> DeviceInfo {
        try await get("/v1/admin/me")
    }

    /// The apps configured in this Worker.
    public func apps() async throws -> [AppSummary] {
        let response: AppsResponse = try await get("/v1/admin/apps")
        return response.apps
    }

    /// Every paired device of this Worker (admin role only).
    public func devices() async throws -> [AdminDevice] {
        let response: DevicesResponse = try await get("/v1/admin/devices")
        return response.devices
    }

    /// Revokes a device, permanently. Any active device may revoke itself (a `read` one too);
    /// revoking another needs the `admin` role. Idempotent: again, it answers the original time.
    /// An unknown id is `AdminError.notFound`. The request has no body.
    @discardableResult
    public func revoke(deviceID: String) async throws -> RevokeResult {
        let path = "/v1/admin/devices/\(QueryEncoding.encode(deviceID))/revoke"
        return try decode(try await send(.post, path, use: .mutation))
    }

    /// The Worker-wide device events, newest first: every `pair` (approved; `note` is the
    /// pairing's label) and `revoke`. That is `GET /v1/admin/log` without `app`.
    public func deviceEvents(limit: Int? = nil, cursor: String? = nil) async throws -> Page<LogEntry> {
        var query: [(String, String)] = []
        Self.appendPaging(&query, limit: limit, cursor: cursor)
        return try await get("/v1/admin/log", query)
    }

    // MARK: - Actions

    public func ban(_ request: BanRequest) async throws -> BanResponse {
        try await post("/v1/admin/ban", request)
    }

    public func unban(_ request: UnbanRequest) async throws -> UnbanResponse {
        try await post("/v1/admin/unban", request)
    }

    // MARK: - Inspection

    public func lookup(app: String, ref: String) async throws -> RefLookup {
        try await get("/v1/admin/lookup", [("app", app), ("ref", ref)])
    }

    public func lookup(app: String, kind: IdentifierKind, identifier: IdentifierInput) async throws -> HashLookup {
        var query = [("app", app), ("kind", kind.rawValue)]
        switch identifier {
        case .value(let value): query.append(("value", value))
        case .hash(let hash): query.append(("hash", hash))
        }
        return try await get("/v1/admin/lookup", query)
    }

    public func bans(app: String, kind: IdentifierKind? = nil, reason: BanReason? = nil,
                     limit: Int? = nil, cursor: String? = nil) async throws -> Page<Ban> {
        var query = [("app", app)]
        if let kind { query.append(("kind", kind.rawValue)) }
        if let reason { query.append(("reason", reason.rawValue)) }
        Self.appendPaging(&query, limit: limit, cursor: cursor)
        return try await get("/v1/admin/bans", query)
    }

    public func checks(app: String, ref: String? = nil, blocked: Bool? = nil, since: Date? = nil,
                       limit: Int? = nil, cursor: String? = nil) async throws -> Page<Check> {
        var query = [("app", app)]
        if let ref { query.append(("ref", ref)) }
        if let blocked { query.append(("blocked", blocked ? "1" : "0")) }
        if let since { query.append(("since", String(since.milliseconds))) }
        Self.appendPaging(&query, limit: limit, cursor: cursor)
        return try await get("/v1/admin/checks", query)
    }

    /// One app's `ban` and `unban` actions, newest first.
    public func log(app: String, limit: Int? = nil, cursor: String? = nil) async throws -> Page<LogEntry> {
        var query = [("app", app)]
        Self.appendPaging(&query, limit: limit, cursor: cursor)
        return try await get("/v1/admin/log", query)
    }

    /// The devices unbanned by support code that have not checked in since, newest first. Their
    /// automatic bans left the list with the unban; Apple's flag and what is left of their
    /// hashes go on that check. Reads the newest `logLimit` log entries and looks up at most
    /// `maxDevices` of the support codes unbanned there.
    public func pendingUnbans(app: String, logLimit: Int = 50, maxDevices: Int = 5) async throws -> [PendingUnban] {
        var seen: Set<String> = []
        var refs: [String] = []
        for entry in try await log(app: app, limit: logLimit).items where entry.action == .unban {
            guard let ref = entry.ref, seen.insert(ref).inserted else { continue }
            refs.append(ref)
            if refs.count == maxDevices { break }
        }
        var pending: [PendingUnban] = []
        for ref in refs {
            let found = try await lookup(app: app, ref: ref)
            if let unban = found.unban, unban.consumedAt == nil {
                pending.append(PendingUnban(ref: ref, scheduledAt: unban.createdAt))
            }
        }
        return pending
    }

    /// The pending unban that banning this `install` would cancel, if its device has one: the
    /// Worker keeps the last decision, so the ban wins and the device stays blocked. A value is
    /// looked up first for its hash, which carries the device's support code.
    public func pendingUnban(app: String, install identifier: IdentifierInput) async throws -> PendingUnban? {
        let hash: String
        switch identifier {
        case .hash(let known): hash = known
        case .value: hash = try await lookup(app: app, kind: .install, identifier: identifier).hash
        }
        guard let ref = SupportCode.ref(installHash: hash),
              let unban = try await lookup(app: app, ref: ref).unban, unban.consumedAt == nil else { return nil }
        return PendingUnban(ref: ref, scheduledAt: unban.createdAt)
    }

    // MARK: - Plumbing

    private static func appendPaging(_ query: inout [(String, String)], limit: Int?, cursor: String?) {
        if let limit { query.append(("limit", String(min(max(limit, 1), 100)))) }
        if let cursor { query.append(("cursor", cursor)) }
    }

    private func get<T: Decodable>(_ path: String, _ query: [(String, String)] = []) async throws -> T {
        try decode(try await send(.get, path, query: query, use: .read))
    }

    private func post<T: Decodable>(_ path: String, _ body: some Encodable) async throws -> T {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try decode(try await send(.post, path, body: try encoder.encode(body), use: .mutation))
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw AdminError.invalidResponse
        }
    }

    /// Builds, authenticates and sends one request; returns the body of a `200`.
    func send(_ method: HTTPRequest.Method, _ path: String, query: [(String, String)] = [],
              body: Data? = nil, use: KeyUse) async throws -> Data {
        var string = baseURL.absoluteString
        while string.hasSuffix("/") { string.removeLast() }
        string += path
        if !query.isEmpty { string += "?" + QueryEncoding.query(query) }
        guard let url = URL(string: string) else { throw AdminError.invalidResponse }

        var headers = ["Accept": "application/json"]
        if body != nil { headers["Content-Type"] = "application/json" }
        let request = try await authenticator.authenticate(
            HTTPRequest(method: method, url: url, headers: headers, body: body), use: use
        )
        return try await Self.perform(request, on: transport)
    }

    /// Sends and maps the answer: the body of a `200`, or an `AdminError`.
    static func perform(_ request: HTTPRequest, on transport: any HTTPTransport) async throws -> Data {
        let response: HTTPResponse
        do {
            response = try await transport.send(request)
        } catch let error as AdminError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw AdminError.transport(error.localizedDescription)
        }
        guard response.status == 200 else { throw AdminError.from(status: response.status, body: response.body) }
        return response.body
    }
}
