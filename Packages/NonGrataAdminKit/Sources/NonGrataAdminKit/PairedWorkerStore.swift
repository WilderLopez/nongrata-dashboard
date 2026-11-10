// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation

/// A Worker this device can administer.
public struct PairedWorker: Codable, Sendable, Hashable, Identifiable {
    public enum Credential: Codable, Sendable, Hashable {
        /// A paired device: requests are signed with the key `keyTag` in the key store.
        case device(deviceID: String, role: DeviceRole, keyTag: String)
        /// DEBUG builds only: the Worker's `ADMIN_TOKEN`, kept in its own Keychain item.
        case adminToken
    }

    public var id: UUID
    /// The Worker's origin, `https://host[:port]`.
    public var url: URL
    public var credential: Credential
    public var addedAt: Date
    /// While the admin has not approved the pairing: the code both sides show. `nil` once active.
    public var pendingVerificationCode: String?
    /// When the claim stops being approvable (10 minutes after the claim, at the latest).
    public var pendingUntil: Date?
    /// App names typed by hand, for a Worker without `GET /v1/admin/apps` (one that predates
    /// pairing, reached with the DEBUG admin token).
    public var knownApps: [String]?
    /// Set when this device's key stopped working (Face ID or Touch ID re-enrolled, or the key is
    /// gone): the Worker must be paired again.
    public var needsPairingAgain: Bool?

    public init(id: UUID = UUID(), url: URL, credential: Credential, addedAt: Date,
                pendingVerificationCode: String? = nil, pendingUntil: Date? = nil, knownApps: [String]? = nil,
                needsPairingAgain: Bool? = nil) {
        self.id = id
        self.url = url
        self.credential = credential
        self.addedAt = addedAt
        self.pendingVerificationCode = pendingVerificationCode
        self.pendingUntil = pendingUntil
        self.knownApps = knownApps
        self.needsPairingAgain = needsPairingAgain
    }

    /// The host (with port if not default), what the app shows as the Worker's name.
    public var host: String {
        guard let host = url.host() else { return url.absoluteString }
        let defaultPort = url.scheme == "http" ? 80 : 443
        if let port = url.port, port != defaultPort { return "\(host):\(port)" }
        return host
    }

    public var isPending: Bool { pendingVerificationCode != nil }

    /// The key no longer works; only removing and pairing again helps.
    public var isKeyLost: Bool { needsPairingAgain == true }

    /// `nil` for the admin token, which can do everything.
    public var role: DeviceRole? {
        if case .device(_, let role, _) = credential { return role }
        return nil
    }

    public var canModify: Bool { role?.canModify ?? true }

    public var deviceID: String? {
        if case .device(let id, _, _) = credential { return id }
        return nil
    }

    public var keyTag: String? {
        if case .device(_, _, let tag) = credential { return tag }
        return nil
    }
}

/// The list of paired Workers, behind a protocol so tests use memory.
@MainActor
public protocol PairedWorkerStore: AnyObject {
    func all() throws(SecretStorageError) -> [PairedWorker]
    /// Inserts, or replaces the one with the same `id`.
    func save(_ worker: PairedWorker) throws(SecretStorageError)
    func remove(id: UUID) throws(SecretStorageError)
    /// Flags a Worker whose key stopped working.
    func markNeedsPairingAgain(id: UUID) throws(SecretStorageError)
    #if DEBUG
    func adminToken(for id: UUID) throws(SecretStorageError) -> String?
    func setAdminToken(_ token: String, for id: UUID) throws(SecretStorageError)
    #endif
}

/// Keeps the list as one JSON item in a `SecretStorage` (the Keychain in the app), so it is
/// updated atomically and never leaves this device.
@MainActor
public final class SecretStoragePairedWorkerStore: PairedWorkerStore {
    private let storage: any SecretStorage
    private static let listKey = "paired-workers.v1"

    public init(storage: any SecretStorage) {
        self.storage = storage
    }

    public func all() throws(SecretStorageError) -> [PairedWorker] {
        guard let data = try storage.data(forKey: Self.listKey) else { return [] }
        do {
            return try JSONDecoder().decode([PairedWorker].self, from: data)
        } catch {
            throw .corrupt
        }
    }

    public func save(_ worker: PairedWorker) throws(SecretStorageError) {
        var list = try all()
        if let index = list.firstIndex(where: { $0.id == worker.id }) {
            list[index] = worker
        } else {
            list.append(worker)
        }
        try write(list)
    }

    /// Flags a Worker whose key stopped working. Does nothing if it is not stored.
    public func markNeedsPairingAgain(id: UUID) throws(SecretStorageError) {
        guard var worker = try all().first(where: { $0.id == id }), !worker.isKeyLost else { return }
        worker.needsPairingAgain = true
        try save(worker)
    }

    public func remove(id: UUID) throws(SecretStorageError) {
        try write(try all().filter { $0.id != id })
        try storage.removeData(forKey: Self.tokenKey(id))
    }

    #if DEBUG
    public func adminToken(for id: UUID) throws(SecretStorageError) -> String? {
        try storage.data(forKey: Self.tokenKey(id)).flatMap { String(data: $0, encoding: .utf8) }
    }

    public func setAdminToken(_ token: String, for id: UUID) throws(SecretStorageError) {
        try storage.set(Data(token.utf8), forKey: Self.tokenKey(id))
    }
    #endif

    private func write(_ list: [PairedWorker]) throws(SecretStorageError) {
        let data: Data
        do {
            data = try JSONEncoder().encode(list)
        } catch {
            throw .corrupt
        }
        try storage.set(data, forKey: Self.listKey)
    }

    private static func tokenKey(_ id: UUID) -> String { "admin-token.\(id.uuidString)" }
}
