// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation
import NonGrataAdminKit
import Observation

/// One app of a Worker, as `GET /v1/admin/apps` lists it. `enforce` and `devicecheck` are
/// unknown (`nil`) for apps typed by hand on a Worker that cannot list them.
struct AppEntry: Hashable, Identifiable {
    var name: String
    var enforce: Bool?
    var devicecheck: Bool?
    /// The Worker remembers which accounts each device has carried: a lookup lists a user's
    /// devices and a device's users. `nil` from a Worker that does not say.
    var linkUsers: Bool?

    var id: String { name }
}

/// An open Worker: its client, what this device may do there, and its apps.
@MainActor
@Observable
final class WorkerSession {
    enum AppsState: Equatable {
        case idle, loading, loaded, failed(String)
    }

    let title: String
    /// `nil` for the demo.
    let workerID: UUID?
    let client: AdminClient
    let isDemo: Bool
    /// `nil` for the admin token.
    let role: DeviceRole?
    let ownDeviceID: String?
    let isPending: Bool
    /// This device's key no longer works: the Worker must be paired again.
    let isKeyLost: Bool
    /// Why this session cannot make requests at all (a token Worker in a release build).
    let unusableReason: String?

    private(set) var apps: [AppEntry] = []
    private(set) var appsState: AppsState = .idle
    /// The app the screens show, when the Worker has more than one. `nil` means the first.
    /// Remembered for the next launch, per Worker.
    var selectedApp: String? {
        didSet {
            guard let key = selectedAppKey, oldValue != selectedApp else { return }
            UserDefaults.standard.set(selectedApp, forKey: key)
        }
    }
    private var selectedAppKey: String? { workerID.map(Self.lastAppKey) }
    /// Where the app chosen last on a Worker is kept, in `UserDefaults`.
    static func lastAppKey(_ workerID: UUID) -> String { "NonGrataLastApp.\(workerID.uuidString)" }
    /// Bumped after a ban or unban, so open lists reload.
    private(set) var changeCount = 0

    private let fallbackApps: [String]

    var canModify: Bool { role?.canModify ?? true }

    /// The app on screen: the chosen one if it still exists, else the first.
    var currentApp: AppEntry? {
        apps.first { $0.name == selectedApp } ?? apps.first
    }
    var hasSeveralApps: Bool { apps.count > 1 }
    /// The device list and its events: admin devices and the admin token (DEVICE-PAIRING.md
    /// section 4). Revoking itself is open to any device, through "Remove This Worker".
    var canManageDevices: Bool { role == nil || role == .admin }

    init(worker: PairedWorker, env: AppEnvironment, onKeyLost: @escaping @MainActor (SigningKeyError) -> Void = { _ in }) {
        title = worker.host
        workerID = worker.id
        isDemo = false
        role = worker.role
        ownDeviceID = worker.deviceID
        isPending = worker.isPending
        isKeyLost = worker.isKeyLost
        fallbackApps = worker.knownApps ?? []
        selectedApp = UserDefaults.standard.string(forKey: Self.lastAppKey(worker.id))

        switch worker.credential {
        case .device(let deviceID, _, let keyTag):
            client = AdminClient(baseURL: worker.url, transport: env.transport,
                                 authenticator: DeviceSignatureAuthenticator(deviceID: deviceID, keyTag: keyTag,
                                                                             keyStore: env.keyStore, onKeyLost: onKeyLost))
            unusableReason = nil
        case .adminToken:
            #if DEBUG
            let token = (try? env.workerStore.adminToken(for: worker.id)) ?? ""
            client = AdminClient(baseURL: worker.url, transport: env.transport, authenticator: BearerTokenAuthenticator(token: token))
            unusableReason = token.isEmpty ? String(localized: "The admin token for this Worker is missing.") : nil
            #else
            client = AdminClient(baseURL: worker.url, transport: env.transport, authenticator: NoAuthenticator())
            unusableReason = String(localized: "This Worker was added by a development build of the app. Remove it and pair this device instead.")
            #endif
        }
    }

    private init(demo: DemoWorker) {
        title = String(localized: "Sample Data")
        workerID = nil
        isDemo = true
        role = .admin
        ownDeviceID = DemoWorker.deviceID
        isPending = false
        isKeyLost = false
        unusableReason = nil
        fallbackApps = []
        client = AdminClient(baseURL: DemoWorker.url, transport: demo, authenticator: NoAuthenticator())
    }

    static func demo() -> WorkerSession {
        WorkerSession(demo: DemoWorker())
    }

    func loadApps(force: Bool = false) async {
        guard unusableReason == nil, !isPending, !isKeyLost else { return }
        if appsState == .loading || (appsState == .loaded && !force) { return }
        appsState = .loading
        do {
            apps = try await client.apps().map { AppEntry(name: $0.app, enforce: $0.enforce, devicecheck: $0.devicecheck, linkUsers: $0.linkUsers) }
            appsState = .loaded
        } catch AdminError.notFound where !fallbackApps.isEmpty {
            // A Worker from before pairing has no /v1/admin/apps: use the names typed by hand.
            apps = fallbackApps.map { AppEntry(name: $0) }
            appsState = .loaded
        } catch {
            appsState = .failed(ErrorText.message(for: error))
        }
    }

    func noteChange() {
        changeCount += 1
    }
}
