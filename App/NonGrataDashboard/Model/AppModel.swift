// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation
import NonGrataAdminKit
import Observation

/// Which Worker the app shows: a paired one, or the sample data (`DemoWorker`).
enum WorkerRef: Hashable {
    case paired(UUID)
    case demo
}

/// The top-level screens. On iPhone, Home is the root and the others are pushed; on iPad and
/// Mac they are the sidebar.
enum Pane: Hashable, CaseIterable {
    case home, bans, activity, settings

    /// The pushed screen that shows the same thing on iPhone.
    var destination: Destination? {
        switch self {
        case .home: nil
        case .bans: .bans
        case .activity: .activity
        case .settings: .settings
        }
    }
}

/// Screens pushed on top of a section.
enum Destination: Hashable {
    case bans
    case activity
    case settings
    /// One device, by its support code. With the hash of its install ID when that is how it was
    /// found, so it can be banned too.
    case device(ref: String, installHash: String? = nil)
    /// Look up, ban or unban an identifier of another type (iCloud, user ID…).
    case identifier
    /// The devices paired with the Worker and their history.
    case devices
}

/// The app's state: the paired Workers, which one is shown, navigation, and one session per
/// open Worker.
@MainActor
@Observable
final class AppModel {
    private(set) var workers: [PairedWorker] = []
    var selectedWorker: WorkerRef? {
        didSet { if oldValue != selectedWorker { path = [] } }
    }
    var section: Pane = .home
    var path: [Destination] = []
    private(set) var isDemoActive = false
    var isAddingWorker = false
    /// A pairing link that arrived by URL, waiting for the pairing sheet.
    var incomingLink: String?
    var storageError: String?
    /// A one-off message for the user (for example, a pairing that was rejected).
    var notice: String?
    #if DEBUG
    /// `-NonGrataDemoPairing YES`: opens the pairing sheet at the verification step, for screenshots.
    var demoPairing: PairedWorker?
    #endif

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
            case "bans": open(.bans, pushing: .bans)
            case "activity", "checks", "log": open(.activity, pushing: .activity)
            case "settings": open(.settings, pushing: .settings)
            case "devices": open(.settings, pushing: .settings, .devices)
            case "identifier", "lookup": path = [.identifier]
            case "device":
                // The sample data is deterministic, so a throwaway demo Worker knows a blocked ref.
                if let ref = DemoWorker().sampleRef() { path = [.device(ref: ref)] }
            default: break
            }
        }
        if defaults.bool(forKey: "NonGrataDemoPairing") {
            demoPairing = PairedWorker(url: DemoWorker.url,
                                       credential: .device(deviceID: DemoWorker.deviceID, role: .admin, keyTag: "demo"),
                                       addedAt: .now, pendingVerificationCode: "482913",
                                       pendingUntil: .now.addingTimeInterval(9 * 60 + 40))
            isAddingWorker = true
        }
        // `-NonGrataOpenLink nongrata://pair?…` opens pairing with that link, like the URL scheme.
        if let link = defaults.string(forKey: "NonGrataOpenLink") {
            incomingLink = link
            isAddingWorker = true
        }
        #endif
    }

    /// Opens a section: on iPad and Mac the sidebar selects it; on iPhone it is pushed on Home.
    private func open(_ section: Pane, pushing destinations: Destination...) {
        self.section = section
        path = destinations
    }

    /// With a sidebar, the section itself is not pushed: drop it from a path seeded for iPhone.
    func trimPathForSidebar() {
        if let first = path.first, first == section.destination { path.removeFirst() }
    }

    func reload() {
        do {
            workers = try env.workerStore.all().sorted { $0.addedAt < $1.addedAt }
            storageError = nil
        } catch {
            storageError = ErrorText.message(for: error)
        }
        // Without a choice, show the only (or first) Worker: most people have one.
        let isValid: Bool
        switch selectedWorker {
        case .paired(let id): isValid = worker(id) != nil
        case .demo: isValid = isDemoActive
        case nil: isValid = false
        }
        if !isValid {
            selectedWorker = workers.first.map { .paired($0.id) } ?? (isDemoActive ? .demo : nil)
        }
    }

    func worker(_ id: UUID) -> PairedWorker? {
        workers.first { $0.id == id }
    }

    /// The Worker on screen.
    var currentWorker: PairedWorker? {
        if case .paired(let id) = selectedWorker { return worker(id) }
        return nil
    }

    /// Every Worker the user can switch to, the demo included while it is on.
    var workerRefs: [WorkerRef] {
        workers.map { .paired($0.id) } + (isDemoActive ? [.demo] : [])
    }

    func title(of ref: WorkerRef) -> String {
        switch ref {
        case .demo: String(localized: "Sample Data")
        case .paired(let id): worker(id)?.host ?? ""
        }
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

    var currentSession: WorkerSession? {
        selectedWorker.flatMap(session(for:))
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
        section = .home
    }

    func endDemo() {
        sessions[.demo] = nil
        isDemoActive = false
        if selectedWorker == .demo {
            selectedWorker = workers.first.map { .paired($0.id) }
            section = .home
        }
    }

    // MARK: Adding and removing

    /// Called after a claim, after approval, and after the debug token form.
    func didSave(_ worker: PairedWorker, select: Bool = true) {
        sessions[.paired(worker.id)] = nil
        reload()
        if select {
            selectedWorker = .paired(worker.id)
            section = .home
        }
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
        if selectedWorker == ref {
            selectedWorker = nil
            section = .home
        }
        reload()
    }

    // MARK: Incoming links

    func handle(url: URL) {
        guard url.scheme?.lowercased() == "nongrata" else { return }
        incomingLink = url.absoluteString
        isAddingWorker = true
    }
}
