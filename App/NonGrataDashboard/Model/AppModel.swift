// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation
import NonGrataAdminKit
import Observation

/// Which Worker the sidebar shows: a paired one, or the demo.
enum WorkerRef: Hashable {
    case paired(UUID)
    case demo
}

/// What the middle column selects for one Worker.
enum Route: Hashable {
    case overview(app: String)
    case bans(app: String)
    case lookup(app: String)
    case checks(app: String)
    case log(app: String)
    case devices
    case worker
}

/// The app's state: the paired Workers, the selection, and one session per open Worker.
@MainActor
@Observable
final class AppModel {
    private(set) var workers: [PairedWorker] = []
    var selectedWorker: WorkerRef? {
        didSet { if oldValue != selectedWorker { route = nil } }
    }
    var route: Route?
    private(set) var isDemoActive = false
    var isAddingWorker = false
    /// A pairing link that arrived by URL, waiting for the Add Worker sheet.
    var incomingLink: String?
    var storageError: String?
    /// A one-off message for the user (for example, a pairing that was rejected).
    var notice: String?

    @ObservationIgnored let env: AppEnvironment
    @ObservationIgnored private var sessions: [WorkerRef: WorkerSession] = [:]

    init(env: AppEnvironment) {
        self.env = env
        reload()
        #if DEBUG
        // For screenshots: `-NonGrataDemo YES [-NonGrataDemoSection bans]` opens the demo directly.
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "NonGrataDemo") {
            startDemo()
            switch defaults.string(forKey: "NonGrataDemoSection") {
            case "bans": route = .bans(app: "myapp")
            case "checks": route = .checks(app: "myapp")
            case "lookup": route = .lookup(app: "myapp")
            case "log": route = .log(app: "myapp")
            case "devices": route = .devices
            case "overview": route = .overview(app: "myapp")
            default: break
            }
        }
        // `-NonGrataOpenLink nongrata://pair?…` opens Add Worker with that link, like the URL scheme.
        if let link = defaults.string(forKey: "NonGrataOpenLink") {
            incomingLink = link
            isAddingWorker = true
        }
        #endif
    }

    func reload() {
        do {
            workers = try env.workerStore.all().sorted { $0.addedAt < $1.addedAt }
            storageError = nil
        } catch {
            storageError = ErrorText.message(for: error)
        }
    }

    func worker(_ id: UUID) -> PairedWorker? {
        workers.first { $0.id == id }
    }

    /// One session per Worker, kept while the app runs so lists survive navigation.
    func session(for ref: WorkerRef) -> WorkerSession? {
        if let existing = sessions[ref] { return existing }
        let session: WorkerSession
        switch ref {
        case .demo:
            guard isDemoActive else { return nil }
            session = WorkerSession.demo()
        case .paired(let id):
            guard let worker = worker(id) else { return nil }
            session = WorkerSession(worker: worker, env: env) { [weak self] _ in self?.keyLost(id) }
        }
        sessions[ref] = session
        return session
    }

    /// The key of this Worker stopped working (Face ID or Touch ID re-enrolled, or the key is
    /// gone): flag it, so the app explains it and offers to pair again.
    func keyLost(_ id: UUID) {
        try? env.workerStore.markNeedsPairingAgain(id: id)
        sessions[.paired(id)] = nil
        reload()
    }

    // MARK: Demo

    func startDemo() {
        isDemoActive = true
        selectedWorker = .demo
    }

    func endDemo() {
        sessions[.demo] = nil
        isDemoActive = false
        if selectedWorker == .demo { selectedWorker = nil }
    }

    // MARK: Adding and removing

    /// Called after a claim, after approval, and after the debug token form.
    func didSave(_ worker: PairedWorker, select: Bool = true) {
        sessions[.paired(worker.id)] = nil
        reload()
        if select { selectedWorker = .paired(worker.id) }
    }

    /// Removes a Worker from this device. With `revoke`, first has this device revoke itself
    /// (any active device may, DEVICE-PAIRING.md section 5); if the Worker already does not know
    /// it (`404`, or `401` once revoked) that is fine. Any other failure is thrown and nothing is
    /// removed, so the user can choose to remove it locally only.
    func remove(_ worker: PairedWorker, revoke: Bool) async throws {
        let ref = WorkerRef.paired(worker.id)
        if revoke, !worker.isPending, !worker.isKeyLost, let deviceID = worker.deviceID, let session = session(for: ref) {
            do {
                try await session.client.revoke(deviceID: deviceID)
            } catch AdminError.notFound, AdminError.unauthorized {
                // Already gone from the Worker.
            }
        }
        if let tag = worker.keyTag { try? env.keyStore.deleteKey(tag: tag) }
        try env.workerStore.remove(id: worker.id)
        sessions[ref] = nil
        if selectedWorker == ref { selectedWorker = nil }
        reload()
    }

    // MARK: Incoming links

    func handle(url: URL) {
        guard url.scheme?.lowercased() == "nongrata" else { return }
        incomingLink = url.absoluteString
        isAddingWorker = true
    }
}
