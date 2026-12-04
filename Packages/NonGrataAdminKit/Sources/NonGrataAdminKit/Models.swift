// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation

// The admin API's JSON, as in `docs/admin-api.yaml` of NonGrata, plus the device routes of
// `docs/DEVICE-PAIRING.md` (draft). Timestamps are Unix milliseconds on the wire and `Date` here.

/// The kind of identifier a hash was made from.
public enum IdentifierKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case idfv, install, icloud, user
    case androidID = "android_id"

    public var id: String { rawValue }
}

/// Why a hash is in the list.
public enum BanReason: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Banned through the admin API.
    case manual
    /// Added by the Worker when a blocked device carried it.
    case propagated

    public var id: String { rawValue }
}

/// What a paired device may do (DEVICE-PAIRING.md section 4).
public enum DeviceRole: String, Codable, CaseIterable, Sendable {
    case read, admin

    public var canModify: Bool { self == .admin }
}

public enum DeviceStatus: String, Codable, Sendable {
    case pending, active
}

/// The `platform` of a claim. Unknown values from the Worker are kept as `.other`.
public enum DevicePlatform: String, Codable, Sendable {
    case ios, ipados, macos, other

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = DevicePlatform(rawValue: raw) ?? .other
    }
}

/// A support code: the 8 uppercase hex characters the blocked app shows.
public enum SupportCode {
    /// Uppercases and trims; `nil` unless it is exactly 8 hex characters.
    public static func normalize(_ input: String) -> String? {
        let code = input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.utf8.count == 8, code.utf8.allSatisfy(isUppercaseHex) else { return nil }
        return code
    }

    /// `true` for a 64-character lowercase hex SHA-256.
    public static func isHash(_ input: String) -> Bool {
        input.utf8.count == 64 && input.utf8.allSatisfy(isLowerHex)
    }

    /// The support code of the device an `install` hash belongs to: its first 8 characters,
    /// uppercased (the Worker derives it the same way). `nil` unless `hash` is a hash.
    public static func ref(installHash hash: String) -> String? {
        isHash(hash) ? String(hash.prefix(8)).uppercased() : nil
    }

    /// What a typed value looks like, to warn when it is probably not the identifier itself.
    public enum Shape: Sendable, Equatable {
        case supportCode, hash, other
    }

    public static func shape(of input: String) -> Shape {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if isHash(value.lowercased()) { return .hash }
        if normalize(value) != nil { return .supportCode }
        return .other
    }

    private static func isUppercaseHex(_ b: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(b) || (UInt8(ascii: "A")...UInt8(ascii: "F")).contains(b)
    }

    private static func isLowerHex(_ b: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(b) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(b)
    }
}

// MARK: - Wire helpers

/// A `0` / `1` integer flag, as `blocked`, `matched` and `bit0` come.
struct WireFlag: Codable {
    var value: Bool

    init(from decoder: any Decoder) throws {
        let int = try decoder.singleValueContainer().decode(Int.self)
        guard int == 0 || int == 1 else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "flag is not 0 or 1"))
        }
        value = int == 1
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(value ? 1 : 0)
    }
}

extension Date {
    init(milliseconds: Int64) {
        self.init(timeIntervalSince1970: TimeInterval(milliseconds) / 1000)
    }

    var milliseconds: Int64 { Int64((timeIntervalSince1970 * 1000).rounded()) }
}

extension KeyedDecodingContainer {
    func millis(_ key: Key) throws -> Date {
        Date(milliseconds: try decode(Int64.self, forKey: key))
    }

    func millisIfPresent(_ key: Key) throws -> Date? {
        try decodeIfPresent(Int64.self, forKey: key).map(Date.init(milliseconds:))
    }

    func flag(_ key: Key) throws -> Bool {
        try decode(WireFlag.self, forKey: key).value
    }

    func optionalFlag(_ key: Key) throws -> Bool? {
        try decodeIfPresent(WireFlag.self, forKey: key)?.value
    }
}

extension KeyedEncodingContainer {
    mutating func encodeMillis(_ date: Date, forKey key: Key) throws {
        try encode(date.milliseconds, forKey: key)
    }

    mutating func encodeMillisIfPresent(_ date: Date?, forKey key: Key) throws {
        try encode(date?.milliseconds, forKey: key)
    }
}

// MARK: - Listings

/// One page of a listing. `nextCursor` is `nil` on the last page.
public struct Page<Item: Sendable & Decodable>: Sendable, Decodable {
    /// `nil` for the Worker-wide device events (`GET /v1/admin/log` without `app`).
    public var app: String?
    public var items: [Item]
    public var nextCursor: String?

    public init(app: String?, items: [Item], nextCursor: String?) {
        self.app = app
        self.items = items
        self.nextCursor = nextCursor
    }

    enum CodingKeys: String, CodingKey {
        case app, items
        case nextCursor = "next_cursor"
    }
}

public struct Ban: Codable, Sendable, Hashable, Identifiable {
    public var hash: String
    public var kind: IdentifierKind
    public var reason: BanReason
    public var note: String?
    public var createdAt: Date
    /// The support code of the device the ban belongs to: the bans with the same `ref` are one
    /// device. `nil` when the Worker cannot tell (a manual ban of a kind other than `install`,
    /// which may match several devices, or an automatic one from before it kept the device).
    public var ref: String?

    public var id: String { hash }

    public init(hash: String, kind: IdentifierKind, reason: BanReason, note: String?, createdAt: Date, ref: String? = nil) {
        self.hash = hash
        self.kind = kind
        self.reason = reason
        self.note = note
        self.createdAt = createdAt
        self.ref = ref
    }

    enum CodingKeys: String, CodingKey {
        case hash, kind, reason, note, ref
        case createdAt = "created_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hash = try c.decode(String.self, forKey: .hash)
        kind = try c.decode(IdentifierKind.self, forKey: .kind)
        reason = try c.decode(BanReason.self, forKey: .reason)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        createdAt = try c.millis(.createdAt)
        // A Worker from before `ref` does not send it: an `install` still says its device.
        ref = try c.decodeIfPresent(String.self, forKey: .ref)
            ?? (kind == .install ? SupportCode.ref(installHash: hash) : nil)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(hash, forKey: .hash)
        try c.encode(kind, forKey: .kind)
        try c.encode(reason, forKey: .reason)
        try c.encode(note, forKey: .note)
        try c.encodeMillis(createdAt, forKey: .createdAt)
        try c.encode(ref, forKey: .ref)
    }
}

/// One row of the banned list: a device with every ban that belongs to it (they share its
/// support code), or one ban the Worker cannot tie to a device.
public struct BanGroup: Sendable, Hashable, Identifiable {
    /// The device's support code; `nil` for a ban on its own.
    public let ref: String?
    /// Newest first, as the Worker lists them. Never empty.
    public private(set) var bans: [Ban]

    public var id: String { ref ?? bans[0].hash }
    public var newest: Ban { bans[0] }
    public var isDevice: Bool { ref != nil }
    /// Every ban came from the Worker, none from an administrator.
    public var isAutomatic: Bool { bans.allSatisfy { $0.reason == .propagated } }
    /// The newest note an administrator left.
    public var note: String? { bans.lazy.compactMap(\.note).first { !$0.isEmpty } }
    /// The kinds it is banned by, each once, in the order of `IdentifierKind.allCases`.
    public var kinds: [IdentifierKind] { IdentifierKind.allCases.filter { kind in bans.contains { $0.kind == kind } } }

    init(ref: String?, first: Ban) {
        self.ref = ref
        bans = [first]
    }

    fileprivate mutating func append(_ ban: Ban) { bans.append(ban) }

    /// What unbans the row. A device goes by its support code, the complete unban: its
    /// automatic bans leave the list at once and the rest on its next check. Its `install`
    /// hash, when the group has it, goes along so that row leaves at once too. A ban on its own
    /// is removed by its hash.
    public func unbanRequest(app: String) -> UnbanRequest {
        guard let ref else { return .identifier(app: app, kind: newest.kind, .hash(newest.hash)) }
        guard let install = bans.first(where: { $0.kind == .install }) else { return UnbanRequest(app: app, ref: ref) }
        return UnbanRequest(app: app, ref: ref, kind: .install, identifier: .hash(install.hash))
    }
}

extension Array where Element == Ban {
    /// One entry per device, in the order of each device's first ban in the list (newest first,
    /// as the Worker sends them). Bans without a support code stay one per entry.
    public func groupedByDevice() -> [BanGroup] {
        var groups: [BanGroup] = []
        var index: [String: Int] = [:]
        for ban in self {
            if let ref = ban.ref, let i = index[ref] {
                groups[i].append(ban)
            } else {
                if let ref = ban.ref { index[ref] = groups.count }
                groups.append(BanGroup(ref: ban.ref, first: ban))
            }
        }
        return groups
    }
}

/// One device in a list of checks: its newest check and how many of the listed ones are its.
public struct DeviceActivity: Sendable, Hashable, Identifiable {
    public var latest: Check
    public var count: Int
    public var id: String { latest.ref ?? latest.id }
}

extension Array where Element == Check {
    /// One entry per support code, in the order of each device's first check in the list (newest
    /// first, as the Worker sends them). Checks without a support code stay one per entry.
    public func groupedByDevice() -> [DeviceActivity] {
        var groups: [DeviceActivity] = []
        var index: [String: Int] = [:]
        for check in self {
            if let ref = check.ref, let i = index[ref] {
                groups[i].count += 1
            } else {
                if let ref = check.ref { index[ref] = groups.count }
                groups.append(DeviceActivity(latest: check, count: 1))
            }
        }
        return groups
    }
}

/// One row of `check_log`. In observation mode `blocked` is what would have been blocked.
public struct Check: Codable, Sendable, Hashable, Identifiable {
    /// The support code. Absent in the checks of a `lookup` by ref (they are all that ref's).
    public var ref: String?
    public var blocked: Bool
    public var matched: Bool
    /// `nil` when Apple was not asked or did not answer.
    public var bit0: Bool?
    public var intent: String?
    /// `ios` or `android`; `nil` in rows older than the Worker's migration 0006, or from a Worker
    /// that does not send it.
    public var platform: String?
    public var createdAt: Date

    /// Not unique on the server (no row id is returned), but unique enough for a list.
    public var id: String { "\(ref ?? "-")-\(createdAt.milliseconds)-\(blocked)-\(matched)-\(String(describing: bit0))-\(intent ?? "")" }

    public init(ref: String?, blocked: Bool, matched: Bool, bit0: Bool?, intent: String?, platform: String? = nil, createdAt: Date) {
        self.ref = ref
        self.blocked = blocked
        self.matched = matched
        self.bit0 = bit0
        self.intent = intent
        self.platform = platform
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case ref, blocked, matched, bit0, intent, platform
        case createdAt = "created_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ref = try c.decodeIfPresent(String.self, forKey: .ref)
        blocked = try c.flag(.blocked)
        matched = try c.flag(.matched)
        bit0 = try c.optionalFlag(.bit0)
        intent = try c.decodeIfPresent(String.self, forKey: .intent)
        platform = try c.decodeIfPresent(String.self, forKey: .platform)
        createdAt = try c.millis(.createdAt)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(ref, forKey: .ref)
        try c.encode(WireFlag(value: blocked), forKey: .blocked)
        try c.encode(WireFlag(value: matched), forKey: .matched)
        try c.encode(bit0.map(WireFlag.init(value:)), forKey: .bit0)
        try c.encode(intent, forKey: .intent)
        try c.encode(platform, forKey: .platform)
        try c.encodeMillis(createdAt, forKey: .createdAt)
    }
}

extension WireFlag {
    init(value: Bool) { self.value = value }
}

/// An admin action: `ban` and `unban` in an app's log, `pair` and `revoke` in the Worker-wide
/// device events (DEVICE-PAIRING.md section 4).
public enum LogAction: Codable, Sendable, Hashable {
    case ban, unban, pair, revoke
    case other(String)

    public var rawValue: String {
        switch self {
        case .ban: "ban"
        case .unban: "unban"
        case .pair: "pair"
        case .revoke: "revoke"
        case .other(let raw): raw
        }
    }

    public init(rawValue: String) {
        switch rawValue {
        case "ban": self = .ban
        case "unban": self = .unban
        case "pair": self = .pair
        case "revoke": self = .revoke
        default: self = .other(rawValue)
        }
    }

    public init(from decoder: any Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

public struct LogEntry: Codable, Sendable, Hashable, Identifiable {
    public var action: LogAction
    public var kind: IdentifierKind?
    public var hash: String?
    public var ref: String?
    /// On `pair`, the pairing's label.
    public var note: String?
    /// The device of a `pair` or `revoke`; `nil` on `ban` and `unban`.
    public var deviceID: String?
    /// `token` or `device:<device_id>`; `nil` in rows older than migration 0003.
    public var actor: String?
    public var createdAt: Date

    public var id: String {
        "\(createdAt.milliseconds)-\(action.rawValue)-\(hash ?? "")-\(ref ?? "")-\(deviceID ?? "")-\(actor ?? "")"
    }

    /// The device that acted, when `actor` is `device:<id>`.
    public var actorDeviceID: String? {
        guard let actor, actor.hasPrefix("device:") else { return nil }
        return String(actor.dropFirst("device:".count))
    }

    public init(action: LogAction, kind: IdentifierKind?, hash: String?, ref: String?, note: String?,
                deviceID: String? = nil, actor: String? = nil, createdAt: Date) {
        self.action = action
        self.kind = kind
        self.hash = hash
        self.ref = ref
        self.note = note
        self.deviceID = deviceID
        self.actor = actor
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case action, kind, hash, ref, note, actor
        case deviceID = "device_id"
        case createdAt = "created_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        action = try c.decode(LogAction.self, forKey: .action)
        kind = try c.decodeIfPresent(IdentifierKind.self, forKey: .kind)
        hash = try c.decodeIfPresent(String.self, forKey: .hash)
        ref = try c.decodeIfPresent(String.self, forKey: .ref)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        deviceID = try c.decodeIfPresent(String.self, forKey: .deviceID)
        actor = try c.decodeIfPresent(String.self, forKey: .actor)
        createdAt = try c.millis(.createdAt)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(action, forKey: .action)
        try c.encode(kind, forKey: .kind)
        try c.encode(hash, forKey: .hash)
        try c.encode(ref, forKey: .ref)
        try c.encode(note, forKey: .note)
        try c.encode(deviceID, forKey: .deviceID)
        try c.encode(actor, forKey: .actor)
        try c.encodeMillis(createdAt, forKey: .createdAt)
    }
}

// MARK: - Actions

/// What identifies a hash in `ban`, `unban` and `lookup`: the raw value (hashed by the Worker
/// and not kept) or the hash itself.
public enum IdentifierInput: Sendable, Hashable {
    case value(String)
    case hash(String)
}

public struct BanRequest: Encodable, Sendable, Hashable {
    public var app: String
    public var kind: IdentifierKind
    public var identifier: IdentifierInput
    public var note: String?

    public init(app: String, kind: IdentifierKind, identifier: IdentifierInput, note: String? = nil) {
        self.app = app
        self.kind = kind
        self.identifier = identifier
        self.note = note
    }

    enum CodingKeys: String, CodingKey { case app, kind, value, hash, note }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(app, forKey: .app)
        try c.encode(kind, forKey: .kind)
        switch identifier {
        case .value(let v): try c.encode(v, forKey: .value)
        case .hash(let h): try c.encode(h, forKey: .hash)
        }
        if let note, !note.isEmpty { try c.encode(note, forKey: .note) }
    }
}

public struct BanResponse: Decodable, Sendable, Hashable {
    public var app: String
    public var kind: IdentifierKind
    public var hash: String
    /// `true` when it was an `install` whose device had an unban pending: the ban cancelled it
    /// (the last decision wins). Absent otherwise.
    public var unbanCancelled: Bool?

    enum CodingKeys: String, CodingKey {
        case app, kind, hash
        case unbanCancelled = "unban_cancelled"
    }
}

/// A `ref` (full unban of a device on its next check), an identifier, or both.
public struct UnbanRequest: Encodable, Sendable, Hashable {
    public var app: String
    public var ref: String?
    /// Sent only together with `identifier`.
    public var kind: IdentifierKind?
    public var identifier: IdentifierInput?

    public init(app: String, ref: String? = nil, kind: IdentifierKind? = nil, identifier: IdentifierInput? = nil) {
        self.app = app
        self.ref = ref
        self.kind = kind
        self.identifier = identifier
    }

    enum CodingKeys: String, CodingKey { case app, ref, kind, value, hash }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(app, forKey: .app)
        try c.encodeIfPresent(ref, forKey: .ref)
        if let kind, let identifier {
            try c.encode(kind, forKey: .kind)
            switch identifier {
            case .value(let v): try c.encode(v, forKey: .value)
            case .hash(let h): try c.encode(h, forKey: .hash)
            }
        }
    }
}

extension UnbanRequest {
    /// Unbans one identifier and, when it is the hash of an `install`, the whole device it
    /// belongs to (by its support code). Removing a hash alone frees no device that is blocked:
    /// Apple's flag stays set and the device adds its identifiers back on its next check.
    public static func identifier(app: String, kind: IdentifierKind, _ identifier: IdentifierInput) -> UnbanRequest {
        var ref: String?
        if kind == .install, case .hash(let hash) = identifier {
            ref = SupportCode.ref(installHash: hash)
        }
        return UnbanRequest(app: app, ref: ref, kind: kind, identifier: identifier)
    }
}

public struct UnbanResponse: Decodable, Sendable, Hashable {
    public var app: String
    public var hash: String?
    public var removed: Bool?
    public var ref: String?
    public var unbanScheduled: Bool?

    enum CodingKeys: String, CodingKey {
        case app, hash, removed, ref
        case unbanScheduled = "unban_scheduled"
    }
}

// MARK: - Lookup

public struct RefLookup: Decodable, Sendable, Hashable {
    public struct Unban: Decodable, Sendable, Hashable {
        public var createdAt: Date
        /// `nil` while the device has not checked in since.
        public var consumedAt: Date?

        enum CodingKeys: String, CodingKey {
            case createdAt = "created_at"
            case consumedAt = "consumed_at"
        }

        public init(createdAt: Date, consumedAt: Date?) {
            self.createdAt = createdAt
            self.consumedAt = consumedAt
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            createdAt = try c.millis(.createdAt)
            consumedAt = try c.millisIfPresent(.consumedAt)
        }
    }

    public var app: String
    public var ref: String
    public var unban: Unban?
    public var checks: [Check]
    /// The accounts seen on this device, the one seen most recently first, 100 at most. `nil`
    /// when the app does not link users (or the Worker is older); empty when it does and none
    /// was seen.
    public var users: [LinkedUser]? = nil
    /// There are more than the 100 of `users`.
    public var usersMore: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case app, ref, unban, checks, users
        case usersMore = "users_more"
    }
}

/// A device unbanned by its support code that has not checked in since.
public struct PendingUnban: Sendable, Hashable, Identifiable {
    public var ref: String
    public var scheduledAt: Date
    public var id: String { ref }

    public init(ref: String, scheduledAt: Date) {
        self.ref = ref
        self.scheduledAt = scheduledAt
    }
}

public struct HashLookup: Decodable, Sendable, Hashable {
    public var app: String
    public var hash: String
    /// `nil` when the hash is not banned.
    public var banned: Ban?
    /// The devices this user was seen on, the one seen most recently first, 100 at most. Only
    /// in a lookup by user ID of an app that links users: `nil` otherwise, empty when it does
    /// and none was seen.
    public var devices: [LinkedDevice]? = nil
    /// There are more than the 100 of `devices`.
    public var devicesMore: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case app, hash, banned, devices
        case devicesMore = "devices_more"
    }

    /// The Worker knows this user: it is banned, or it was seen on a device. A value that is
    /// neither may not be a user ID at all.
    public var isKnownUser: Bool { banned != nil || devices?.isEmpty == false }
}

/// A device a user was seen on: one of the `devices` of a lookup by user ID.
public struct LinkedDevice: Decodable, Sendable, Hashable, Identifiable {
    public var ref: String
    /// The hash of the device's install ID: what bans that one device.
    public var installHash: String
    public var firstSeen: Date
    /// Renewed once a day at most, so it may be a day behind the device's last check.
    public var lastSeen: Date
    /// The device's last check: blocked (in observation mode, it would have been) or let in.
    /// `nil` with no check in the last 30 days.
    public var blocked: Bool?

    public var id: String { ref }

    public init(ref: String, installHash: String, firstSeen: Date, lastSeen: Date, blocked: Bool?) {
        self.ref = ref
        self.installHash = installHash
        self.firstSeen = firstSeen
        self.lastSeen = lastSeen
        self.blocked = blocked
    }

    enum CodingKeys: String, CodingKey {
        case ref, blocked
        case installHash = "install_hash"
        case firstSeen = "first_seen"
        case lastSeen = "last_seen"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ref = try c.decode(String.self, forKey: .ref)
        installHash = try c.decode(String.self, forKey: .installHash)
        firstSeen = try c.millis(.firstSeen)
        lastSeen = try c.millis(.lastSeen)
        blocked = try c.optionalFlag(.blocked)
    }
}

/// A user seen on a device: one of the `users` of a lookup by support code. Only its hash: the
/// Worker cannot say who it is.
public struct LinkedUser: Decodable, Sendable, Hashable, Identifiable {
    public var hash: String
    public var firstSeen: Date
    public var lastSeen: Date
    public var banned: Bool

    public var id: String { hash }

    public init(hash: String, firstSeen: Date, lastSeen: Date, banned: Bool) {
        self.hash = hash
        self.firstSeen = firstSeen
        self.lastSeen = lastSeen
        self.banned = banned
    }

    enum CodingKeys: String, CodingKey {
        case hash, banned
        case firstSeen = "first_seen"
        case lastSeen = "last_seen"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hash = try c.decode(String.self, forKey: .hash)
        firstSeen = try c.millis(.firstSeen)
        lastSeen = try c.millis(.lastSeen)
        banned = try c.flag(.banned)
    }
}

// MARK: - Device routes (DEVICE-PAIRING.md, draft)

/// `GET /v1/admin/me`.
public struct DeviceInfo: Codable, Sendable, Hashable {
    public var deviceID: String
    public var name: String
    public var platform: DevicePlatform
    public var role: DeviceRole
    public var status: DeviceStatus
    public var createdAt: Date

    public init(deviceID: String, name: String, platform: DevicePlatform, role: DeviceRole, status: DeviceStatus, createdAt: Date) {
        self.deviceID = deviceID
        self.name = name
        self.platform = platform
        self.role = role
        self.status = status
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case deviceID = "device_id"
        case name, platform, role, status
        case createdAt = "created_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deviceID = try c.decode(String.self, forKey: .deviceID)
        name = try c.decode(String.self, forKey: .name)
        platform = try c.decode(DevicePlatform.self, forKey: .platform)
        role = try c.decode(DeviceRole.self, forKey: .role)
        status = try c.decode(DeviceStatus.self, forKey: .status)
        createdAt = try c.millis(.createdAt)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(deviceID, forKey: .deviceID)
        try c.encode(name, forKey: .name)
        try c.encode(platform, forKey: .platform)
        try c.encode(role, forKey: .role)
        try c.encode(status, forKey: .status)
        try c.encodeMillis(createdAt, forKey: .createdAt)
    }
}

/// One entry of `GET /v1/admin/apps`.
public struct AppSummary: Codable, Sendable, Hashable, Identifiable {
    public var app: String
    /// `false`: observation mode, the Worker answers `ok` and only records what it would block.
    public var enforce: Bool
    /// Whether the Worker has the Apple DeviceCheck key for this app.
    public var devicecheck: Bool
    /// Whether the Worker remembers which users each device has carried, so a lookup can list
    /// a user's devices and a device's users. `nil` from a Worker older than that.
    public var linkUsers: Bool?

    public var id: String { app }

    public init(app: String, enforce: Bool, devicecheck: Bool, linkUsers: Bool? = nil) {
        self.app = app
        self.enforce = enforce
        self.devicecheck = devicecheck
        self.linkUsers = linkUsers
    }

    enum CodingKeys: String, CodingKey {
        case app, enforce, devicecheck
        case linkUsers = "link_users"
    }
}

struct AppsResponse: Codable, Sendable {
    var apps: [AppSummary]
}

/// One entry of `GET /v1/admin/devices`. Never includes the public key.
public struct AdminDevice: Codable, Sendable, Hashable, Identifiable {
    public var deviceID: String
    public var name: String
    public var platform: DevicePlatform
    public var role: DeviceRole
    public var status: DeviceStatus
    public var createdAt: Date
    public var lastUsedAt: Date?
    public var revokedAt: Date?

    public var id: String { deviceID }
    public var isRevoked: Bool { revokedAt != nil }

    public init(deviceID: String, name: String, platform: DevicePlatform, role: DeviceRole, status: DeviceStatus,
                createdAt: Date, lastUsedAt: Date?, revokedAt: Date?) {
        self.deviceID = deviceID
        self.name = name
        self.platform = platform
        self.role = role
        self.status = status
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
        self.revokedAt = revokedAt
    }

    enum CodingKeys: String, CodingKey {
        case deviceID = "device_id"
        case name, platform, role, status
        case createdAt = "created_at"
        case lastUsedAt = "last_used_at"
        case revokedAt = "revoked_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deviceID = try c.decode(String.self, forKey: .deviceID)
        name = try c.decode(String.self, forKey: .name)
        platform = try c.decode(DevicePlatform.self, forKey: .platform)
        role = try c.decode(DeviceRole.self, forKey: .role)
        status = try c.decode(DeviceStatus.self, forKey: .status)
        createdAt = try c.millis(.createdAt)
        lastUsedAt = try c.millisIfPresent(.lastUsedAt)
        revokedAt = try c.millisIfPresent(.revokedAt)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(deviceID, forKey: .deviceID)
        try c.encode(name, forKey: .name)
        try c.encode(platform, forKey: .platform)
        try c.encode(role, forKey: .role)
        try c.encode(status, forKey: .status)
        try c.encodeMillis(createdAt, forKey: .createdAt)
        try c.encodeMillisIfPresent(lastUsedAt, forKey: .lastUsedAt)
        try c.encodeMillisIfPresent(revokedAt, forKey: .revokedAt)
    }
}

struct DevicesResponse: Codable, Sendable {
    var devices: [AdminDevice]
}

/// `POST /v1/admin/devices/{id}/revoke`. Idempotent: a second call answers the original time.
public struct RevokeResult: Codable, Sendable, Hashable {
    public var deviceID: String
    public var revokedAt: Date

    public init(deviceID: String, revokedAt: Date) {
        self.deviceID = deviceID
        self.revokedAt = revokedAt
    }

    enum CodingKeys: String, CodingKey {
        case deviceID = "device_id"
        case revokedAt = "revoked_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deviceID = try c.decode(String.self, forKey: .deviceID)
        revokedAt = try c.millis(.revokedAt)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(deviceID, forKey: .deviceID)
        try c.encodeMillis(revokedAt, forKey: .revokedAt)
    }
}

/// `POST /v1/pair/claim` body (DEVICE-PAIRING.md section 2.2).
struct PairingClaimRequest: Encodable, Sendable, Equatable {
    var id: String
    var secret: String
    var publicKey: String
    var name: String
    var platform: DevicePlatform
    var proof: String

    enum CodingKeys: String, CodingKey {
        case id, secret, name, platform, proof
        case publicKey = "public_key"
    }
}

/// `POST /v1/pair/claim` answer.
public struct PairingClaimResponse: Decodable, Sendable, Hashable {
    public var deviceID: String
    public var role: DeviceRole
    public var verificationCode: String

    enum CodingKeys: String, CodingKey {
        case deviceID = "device_id"
        case role
        case verificationCode = "verification_code"
    }
}
