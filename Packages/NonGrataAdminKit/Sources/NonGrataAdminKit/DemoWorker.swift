// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation

/// An in-memory Worker with sample data, for demo mode (App Review, screenshots) and tests.
/// It answers the same JSON as a real Worker, so the whole client stack runs unchanged; only
/// the transport is fake. It never opens a connection.
@MainActor
public final class DemoWorker: HTTPTransport {
    public static let url = URL(string: "https://nongrata-demo.example.com")!
    public static let deviceID = "demo-device"

    private struct AppState {
        var summary: AppSummary
        var prefix: String
        var bans: [Ban]
        var checks: [Check]
        var log: [LogEntry]
        var pendingUnbans: [String: Date] = [:]
        var links: [Link] = []
        /// A user ID that is banned and has devices, for trying a lookup.
        var sampleUserID: String?
    }

    /// A user seen on a device, both as hashes.
    private struct Link {
        var user: String
        var install: String
        var firstSeen: Date
        var lastSeen: Date
    }

    private var apps: [String: AppState] = [:]
    private var appOrder: [String] = []
    private var devices: [AdminDevice]
    /// The Worker-wide log: `pair` and `revoke`.
    private var deviceEvents: [LogEntry] = []
    private let now: () -> Date
    /// Every request received, newest last.
    public private(set) var requests: [HTTPRequest] = []

    public init(now: @escaping () -> Date = Date.init) {
        self.now = now
        let t = now()
        devices = [
            AdminDevice(deviceID: Self.deviceID, name: "My iPhone", platform: .ios, role: .admin, status: .active,
                        createdAt: t.addingTimeInterval(-86_400 * 12), lastUsedAt: t, revokedAt: nil),
            AdminDevice(deviceID: "dev-ipad-2", name: "Support iPad", platform: .ipados, role: .read, status: .active,
                        createdAt: t.addingTimeInterval(-86_400 * 5), lastUsedAt: t.addingTimeInterval(-3_600 * 6), revokedAt: nil),
            AdminDevice(deviceID: "dev-old-phone", name: "Old iPhone", platform: .ios, role: .admin, status: .active,
                        createdAt: t.addingTimeInterval(-86_400 * 90), lastUsedAt: t.addingTimeInterval(-86_400 * 40),
                        revokedAt: t.addingTimeInterval(-86_400 * 30)),
        ]
        for device in devices {
            deviceEvents.append(LogEntry(action: .pair, kind: nil, hash: nil, ref: nil, note: device.name,
                                         deviceID: device.deviceID, actor: "token", createdAt: device.createdAt))
            if let revoked = device.revokedAt {
                deviceEvents.append(LogEntry(action: .revoke, kind: nil, hash: nil, ref: nil, note: nil,
                                             deviceID: device.deviceID, actor: "device:\(Self.deviceID)", createdAt: revoked))
            }
        }
        deviceEvents.sort { $0.createdAt > $1.createdAt }
        // A real Worker lists the HASH_PREFIX_ suffix in lowercase, so a "-" shows up as "_".
        addApp(AppSummary(app: "myapp", enforce: true, devicecheck: true, linkUsers: true), seed: 1, bans: 137, checks: 240)
        addApp(AppSummary(app: "myapp_beta", enforce: false, devicecheck: false, linkUsers: false), seed: 2, bans: 12, checks: 60)
    }

    // MARK: - Sample data

    private func addApp(_ summary: AppSummary, seed: Int, bans banCount: Int, checks checkCount: Int) {
        let t = now()
        let prefix = "\(summary.app)-ban-v1"
        let notes = ["spam", "chargeback fraud", "harassment reported by users", "ban evasion", nil, "bot signups", nil]
        let refs = (0..<24).map { Self.ref(forInstall: "install-\(seed)-\($0)", prefix: prefix) }
        // Six bans at a time, newest first: a device banned by its install ID with the two
        // automatic bans its next check added, two bans the Worker cannot tie to a device, and a
        // device banned that has not come back. The first six devices are the ones the checks
        // below show blocked.
        let pattern: [(kind: IdentifierKind, propagated: Bool)] = [
            (.icloud, true), (.idfv, true), (.install, false), (.user, false), (.idfv, false), (.install, false),
        ]
        var bans: [Ban] = []
        for i in 0..<banCount {
            let (kind, propagated) = pattern[i % pattern.count]
            let install = i % pattern.count == 5 ? "install-\(seed)-alone-\(i)" : "install-\(seed)-\(i / pattern.count * 4)"
            let hash = Self.sha256Hex("\(prefix):\(kind.rawValue):\(kind == .install ? install : "sample-\(seed)-\(i)")")
            bans.append(Ban(
                hash: hash,
                kind: kind,
                reason: propagated ? .propagated : .manual,
                note: propagated ? nil : notes[i % notes.count],
                createdAt: t.addingTimeInterval(-Double(i) * 3_600 * 7 - 600),
                ref: kind == .install || propagated ? Self.ref(forInstall: install, prefix: prefix) : nil
            ))
        }
        let intents = ["launch", "foreground", "login", "signup", "launch", "foreground"]
        var checks: [Check] = []
        for i in 0..<checkCount {
            let blocked = i % 4 == 0
            // One device in four is an Android phone, never asked to Apple. None of them is banned:
            // the bans above are on the devices whose number is a multiple of four.
            let android = i % refs.count % 4 == 3
            checks.append(Check(
                ref: refs[i % refs.count],
                blocked: blocked,
                matched: blocked && i % 8 == 0,
                bit0: summary.devicecheck && !android ? (blocked ? true : (i % 5 == 0 ? nil : false)) : nil,
                intent: intents[i % intents.count],
                platform: android ? "android" : "ios",
                createdAt: t.addingTimeInterval(-Double(i) * 1_700 - 120)
            ))
        }
        // The first device has a longer past, all of it let in: more than a lookup brings.
        for i in 0..<45 {
            checks.append(Check(ref: refs[0], blocked: false, matched: false, bit0: summary.devicecheck ? false : nil,
                                intent: intents[i % intents.count], platform: "ios",
                                createdAt: t.addingTimeInterval(-Double(checkCount) * 1_700 - Double(i + 1) * 9 * 3_600)))
        }
        var log: [LogEntry] = []
        for (i, ban) in bans.enumerated() where ban.reason == .manual && i < 60 {
            // Rows older than migration 0003 have no actor.
            log.append(LogEntry(action: .ban, kind: ban.kind, hash: ban.hash, ref: nil, note: ban.note,
                                actor: i > 40 ? nil : (i % 2 == 0 ? "device:\(Self.deviceID)" : "token"), createdAt: ban.createdAt))
        }
        log.append(LogEntry(action: .unban, kind: nil, hash: nil, ref: refs[3], note: nil, actor: "token",
                            createdAt: t.addingTimeInterval(-86_400 * 2)))
        log.sort { $0.createdAt > $1.createdAt }

        var state = AppState(summary: summary, prefix: prefix, bans: bans, checks: checks, log: log)
        state.pendingUnbans[refs[3]] = t.addingTimeInterval(-86_400 * 2)
        if summary.linkUsers == true {
            // The first banned user ID was seen on four devices: two blocked on their last
            // check, one let in and one gone for months. The first device carried a second
            // account too, not banned, which another device shares.
            func install(_ name: String) -> String { Self.sha256Hex("\(prefix):install:\(name)") }
            func link(_ user: String, _ name: String, first: Double, last: Double) -> Link {
                Link(user: Self.sha256Hex("\(prefix):user:\(user)"), install: install(name),
                     firstSeen: t.addingTimeInterval(-first * 86_400), lastSeen: t.addingTimeInterval(-last * 86_400))
            }
            let banned = "sample-\(seed)-3"
            let other = "sample-\(seed)-other"
            state.sampleUserID = banned
            state.links = [
                link(banned, "install-\(seed)-0", first: 40, last: 0.01),
                link(banned, "install-\(seed)-4", first: 21, last: 0.2),
                link(banned, "install-\(seed)-5", first: 9, last: 0.3),
                link(banned, "install-\(seed)-gone", first: 150, last: 70),
                link(other, "install-\(seed)-0", first: 12, last: 3),
                link(other, "install-\(seed)-2", first: 30, last: 0.1),
            ]
        }
        apps[summary.app] = state
        appOrder.append(summary.app)
    }

    /// A support code that has checks in the sample data, for trying Lookup.
    public func sampleRef(app: String = "myapp") -> String? {
        apps[app]?.checks.first(where: \.blocked)?.ref
    }

    /// A user ID that is banned and was seen on several devices, for trying a lookup. `nil` for
    /// an app that does not link users.
    public func sampleUserID(app: String = "myapp") -> String? {
        apps[app]?.sampleUserID
    }

    /// The hash of `sampleUserID`, as a lookup by support code lists it.
    public func sampleUserHash(app: String = "myapp") -> String? {
        apps[app].flatMap { state in state.sampleUserID.map { Self.sha256Hex("\(state.prefix):user:\($0)") } }
    }

    static func sha256Hex(_ s: String) -> String { Digest.sha256Hex(Data(s.utf8)) }

    static func ref(forInstall install: String, prefix: String) -> String {
        String(sha256Hex("\(prefix):install:\(install)").prefix(8)).uppercased()
    }

    // MARK: - HTTPTransport

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        requests.append(request)
        guard let components = URLComponents(url: request.url, resolvingAgainstBaseURL: false) else {
            return error(400, "bad request")
        }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] where query[item.name] == nil {
            query[item.name] = item.value ?? ""
        }
        let body = request.body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let path = components.path

        switch (request.method, path) {
        case (.get, "/v1/admin/me"):
            let me = devices[0]
            return ok(DeviceInfo(deviceID: me.deviceID, name: me.name, platform: me.platform, role: me.role,
                                 status: me.status, createdAt: me.createdAt))
        case (.get, "/v1/admin/apps"):
            return ok(AppsResponse(apps: appOrder.compactMap { apps[$0]?.summary }))
        case (.get, "/v1/admin/devices"):
            return ok(DevicesResponse(devices: devices))
        case (.post, _) where path.hasPrefix("/v1/admin/devices/") && path.hasSuffix("/revoke"):
            let id = String(path.dropFirst("/v1/admin/devices/".count).dropLast("/revoke".count))
            guard let index = devices.firstIndex(where: { $0.deviceID == id }) else { return error(404, "not_found") }
            if devices[index].revokedAt == nil {
                devices[index].revokedAt = now()
                deviceEvents.insert(LogEntry(action: .revoke, kind: nil, hash: nil, ref: nil, note: nil, deviceID: id,
                                             actor: "device:\(Self.deviceID)", createdAt: now()), at: 0)
            }
            return ok(RevokeResult(deviceID: id, revokedAt: devices[index].revokedAt!))
        case (.get, "/v1/admin/log") where query["app"] == nil:
            return page(nil, deviceEvents, query)
        default:
            break
        }

        let appName = (request.method == .get ? query["app"] : body["app"] as? String) ?? ""
        guard !appName.isEmpty else { return error(400, "invalid app") }
        guard var state = apps[appName] else { return error(400, "app not configured") }
        defer { apps[appName] = state }

        switch (request.method, path) {
        case (.get, "/v1/admin/bans"):
            var items = state.bans
            if let kind = query["kind"] {
                guard let k = IdentifierKind(rawValue: kind) else { return error(400, "invalid kind") }
                items = items.filter { $0.kind == k }
            }
            if let reason = query["reason"] {
                guard let r = BanReason(rawValue: reason) else { return error(400, "invalid reason") }
                items = items.filter { $0.reason == r }
            }
            return page(appName, items, query)
        case (.get, "/v1/admin/checks"):
            var items = state.checks
            if let ref = query["ref"] {
                guard let r = SupportCode.normalize(ref) else { return error(400, "invalid ref") }
                items = items.filter { $0.ref == r }
            }
            if let blocked = query["blocked"] {
                guard blocked == "0" || blocked == "1" else { return error(400, "invalid blocked") }
                items = items.filter { $0.blocked == (blocked == "1") }
            }
            if let since = query["since"] {
                guard let ms = Int64(since) else { return error(400, "invalid since") }
                items = items.filter { $0.createdAt.milliseconds >= ms }
            }
            return page(appName, items, query)
        case (.get, "/v1/admin/log"):
            return page(appName, state.log, query)
        case (.get, "/v1/admin/lookup"):
            if let ref = query["ref"] {
                guard let r = SupportCode.normalize(ref) else { return error(400, "invalid ref") }
                let checks = state.checks.filter { $0.ref == r }.prefix(20).map {
                    Check(ref: nil, blocked: $0.blocked, matched: $0.matched, bit0: $0.bit0, intent: $0.intent, platform: $0.platform,
                          createdAt: $0.createdAt)
                }
                let unban = state.pendingUnbans[r].map { DemoUnban(created_at: $0.milliseconds, consumed_at: nil) }
                var users: [DemoLinkedUser]?
                if state.summary.linkUsers == true {
                    users = state.links.filter { SupportCode.ref(installHash: $0.install) == r }
                        .sorted { $0.lastSeen > $1.lastSeen }
                        .map { link in
                            DemoLinkedUser(hash: link.user, first_seen: link.firstSeen.milliseconds, last_seen: link.lastSeen.milliseconds,
                                           banned: state.bans.contains { $0.hash == link.user } ? 1 : 0)
                        }
                }
                return ok(DemoRefLookup(app: appName, ref: r, unban: unban, checks: Array(checks),
                                        users: users.map { Array($0.prefix(100)) }, users_more: users.map { $0.count > 100 }))
            }
            if valueIsHash(kind: query["kind"], value: query["value"], hash: query["hash"]) { return error(400, "value is a hash") }
            guard let hash = resolveHash(state, kind: query["kind"], value: query["value"], hash: query["hash"]) else {
                return error(400, "missing ref, value or hash")
            }
            var devices: [DemoLinkedDevice]?
            if query["kind"] == "user", state.summary.linkUsers == true {
                devices = state.links.filter { $0.user == hash }
                    .sorted { $0.lastSeen > $1.lastSeen }
                    .compactMap { link in
                        guard let ref = SupportCode.ref(installHash: link.install) else { return nil }
                        // The checks are newest first: the first of that device is its last one.
                        let last = state.checks.first { $0.ref == ref }
                        return DemoLinkedDevice(ref: ref, install_hash: link.install, first_seen: link.firstSeen.milliseconds,
                                                last_seen: link.lastSeen.milliseconds, blocked: last.map { $0.blocked ? 1 : 0 })
                    }
            }
            return ok(DemoHashLookup(app: appName, hash: hash, banned: state.bans.first { $0.hash == hash },
                                     devices: devices.map { Array($0.prefix(100)) }, devices_more: devices.map { $0.count > 100 }))
        case (.post, "/v1/admin/ban"):
            guard let kindName = body["kind"] as? String, let kind = IdentifierKind(rawValue: kindName) else {
                return error(400, "invalid kind")
            }
            if valueIsHash(kind: kindName, value: body["value"] as? String, hash: body["hash"] as? String) {
                return error(400, "value is a hash")
            }
            guard let hash = resolveHash(state, kind: kindName, value: body["value"] as? String, hash: body["hash"] as? String) else {
                return error(400, "missing value or hash")
            }
            let note = (body["note"] as? String).map { String($0.prefix(500)) }
            state.bans.removeAll { $0.hash == hash }
            // Like the Worker: only an install says which device it is.
            state.bans.insert(Ban(hash: hash, kind: kind, reason: .manual, note: note, createdAt: now(),
                                  ref: kind == .install ? SupportCode.ref(installHash: hash) : nil), at: 0)
            state.log.insert(LogEntry(action: .ban, kind: kind, hash: hash, ref: nil, note: note,
                                      deviceID: nil, actor: "device:\(Self.deviceID)", createdAt: now()), at: 0)
            // Like the Worker: the last decision wins, so banning an install cancels its
            // device's pending unban. Other kinds do not say which device they are.
            var cancelled: Bool?
            if kind == .install, let ref = SupportCode.ref(installHash: hash),
               state.pendingUnbans.removeValue(forKey: ref) != nil {
                cancelled = true
            }
            return ok(BanResponseOut(app: appName, kind: kind.rawValue, hash: hash, unban_cancelled: cancelled))
        case (.post, "/v1/admin/unban"):
            var out = UnbanOut(app: appName)
            let ref = (body["ref"] as? String).flatMap(SupportCode.normalize)
            if body["ref"] != nil, ref == nil { return error(400, "invalid ref") }
            let kindName = body["kind"] as? String
            if valueIsHash(kind: kindName, value: body["value"] as? String, hash: body["hash"] as? String) {
                return error(400, "value is a hash")
            }
            let hash = resolveHash(state, kind: kindName, value: body["value"] as? String, hash: body["hash"] as? String)
            guard ref != nil || hash != nil else { return error(400, "missing value, hash or ref") }
            if let hash {
                out.hash = hash
                out.removed = state.bans.contains { $0.hash == hash }
                state.bans.removeAll { $0.hash == hash }
            }
            if let ref {
                out.ref = ref
                out.unban_scheduled = true
                state.pendingUnbans[ref] = now()
                // Like the Worker: the automatic bans that device propagated go at once.
                state.bans.removeAll { $0.reason == .propagated && $0.ref == ref }
                // The Worker also makes the device let go of the banned users it carried, but
                // on the check that consumes the unban. No device checks in here, so the
                // links stay, as they do on a Worker while the unban is pending.
            }
            state.log.insert(LogEntry(action: .unban, kind: kindName.flatMap(IdentifierKind.init(rawValue:)), hash: hash,
                                      ref: ref, note: nil, deviceID: nil, actor: "device:\(Self.deviceID)", createdAt: now()), at: 0)
            return ok(out)
        default:
            return error(404, "not_found")
        }
    }

    // MARK: - Helpers

    /// Like the Worker: a hash in `value` would be hashed again and match nothing. A `user`
    /// value may have that shape and is accepted.
    private func valueIsHash(kind: String?, value: String?, hash: String?) -> Bool {
        if let hash, SupportCode.isHash(hash) { return false }
        guard let kind, ["idfv", "install", "icloud"].contains(kind), let value else { return false }
        return SupportCode.isHash(value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    private func resolveHash(_ state: AppState, kind: String?, value: String?, hash: String?) -> String? {
        if let hash, SupportCode.isHash(hash) { return hash }
        guard let kind, IdentifierKind(rawValue: kind) != nil, let value, !value.isEmpty else { return nil }
        return Self.sha256Hex("\(state.prefix):\(kind):\(Self.normalize(kind: kind, value: value))")
    }

    /// Like the Worker's `normalizeValue`: space, tab and line breaks go from both ends; the
    /// UUID kinds have a-z uppercased; a user ID has A-Z lowercased, and only those ("Ñ" stays).
    static func normalize(kind: String, value: String) -> String {
        let trimmed = value.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r"))
        func mapped(_ range: ClosedRange<Character>, _ change: (Character) -> String) -> String {
            String(trimmed.flatMap { range.contains($0) && $0.isASCII ? change($0) : String($0) })
        }
        switch kind {
        case "idfv", "install": return mapped("a"..."z") { $0.uppercased() }
        case "user": return mapped("A"..."Z") { $0.lowercased() }
        default: return trimmed
        }
    }

    private func page<Item: Encodable>(_ app: String?, _ items: [Item], _ query: [String: String]) -> HTTPResponse {
        let limit: Int
        if let raw = query["limit"] {
            guard let l = Int(raw), (1...100).contains(l) else { return error(400, "invalid limit") }
            limit = l
        } else {
            limit = 50
        }
        var offset = 0
        if let cursor = query["cursor"] {
            guard let data = Base64URL.decode(cursor), let text = String(data: data, encoding: .utf8),
                  text.hasPrefix("demo:"), let o = Int(text.dropFirst(5)), o >= 0 else {
                return error(400, "invalid cursor")
            }
            offset = o
        }
        let slice = Array(items.dropFirst(offset).prefix(limit))
        let end = offset + slice.count
        let next = end < items.count ? Base64URL.encode(Data("demo:\(end)".utf8)) : nil
        return ok(DemoPage(app: app, items: slice, next_cursor: next))
    }

    private func ok(_ value: some Encodable) -> HTTPResponse {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return HTTPResponse(status: 200, body: (try? encoder.encode(value)) ?? Data("{}".utf8))
    }

    private func error(_ status: Int, _ message: String) -> HTTPResponse {
        HTTPResponse(status: status, body: Data(#"{"error":"\#(message)"}"#.utf8))
    }
}

// The answers that have no `Encodable` model in the client.
private struct DemoPage<Item: Encodable>: Encodable {
    var app: String?
    var items: [Item]
    var next_cursor: String?

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(app, forKey: .app)
        try c.encode(items, forKey: .items)
        try c.encode(next_cursor, forKey: .next_cursor)
    }

    enum CodingKeys: String, CodingKey { case app, items, next_cursor }
}

private struct DemoUnban: Encodable {
    var created_at: Int64
    var consumed_at: Int64?

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(created_at, forKey: .created_at)
        try c.encode(consumed_at, forKey: .consumed_at)
    }

    enum CodingKeys: String, CodingKey { case created_at, consumed_at }
}

private struct DemoRefLookup: Encodable {
    var app: String
    var ref: String
    var unban: DemoUnban?
    var checks: [Check]
    var users: [DemoLinkedUser]?
    var users_more: Bool?

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(app, forKey: .app)
        try c.encode(ref, forKey: .ref)
        try c.encode(unban, forKey: .unban)
        try c.encode(checks, forKey: .checks)
        // Absent, not null, for an app that does not link users.
        try c.encodeIfPresent(users, forKey: .users)
        try c.encodeIfPresent(users_more, forKey: .users_more)
    }

    enum CodingKeys: String, CodingKey { case app, ref, unban, checks, users, users_more }
}

private struct DemoLinkedUser: Encodable {
    var hash: String
    var first_seen: Int64
    var last_seen: Int64
    var banned: Int
}

private struct DemoLinkedDevice: Encodable {
    var ref: String
    var install_hash: String
    var first_seen: Int64
    var last_seen: Int64
    var blocked: Int?

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ref, forKey: .ref)
        try c.encode(install_hash, forKey: .install_hash)
        try c.encode(first_seen, forKey: .first_seen)
        try c.encode(last_seen, forKey: .last_seen)
        try c.encode(blocked, forKey: .blocked)
    }

    enum CodingKeys: String, CodingKey { case ref, install_hash, first_seen, last_seen, blocked }
}

private struct DemoHashLookup: Encodable {
    var app: String
    var hash: String
    var banned: Ban?
    var devices: [DemoLinkedDevice]?
    var devices_more: Bool?

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(app, forKey: .app)
        try c.encode(hash, forKey: .hash)
        try c.encode(banned, forKey: .banned)
        try c.encodeIfPresent(devices, forKey: .devices)
        try c.encodeIfPresent(devices_more, forKey: .devices_more)
    }

    enum CodingKeys: String, CodingKey { case app, hash, banned, devices, devices_more }
}

private struct BanResponseOut: Encodable {
    var app: String
    var kind: String
    var hash: String
    var unban_cancelled: Bool?
}

private struct UnbanOut: Encodable {
    var app: String
    var hash: String?
    var removed: Bool?
    var ref: String?
    var unban_scheduled: Bool?
}
