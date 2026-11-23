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

    /// The section a pushed screen is, where there is a sidebar.
    init?(_ destination: Destination) {
        guard let pane = Pane.allCases.first(where: { $0.destination == destination }) else { return nil }
        self = pane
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
    /// One account, by the hash of its user ID: banned or not, and the devices it was used on.
    case account(hash: String)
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
        didSet {
            guard oldValue != selectedWorker else { return }
            path = []
            // Remembered for the next launch. The sample data is not: it starts off.
            if case .paired(let id) = selectedWorker {
                UserDefaults.standard.set(id.uuidString, forKey: Self.lastWorkerKey)
            }
        }
    }
    private static let lastWorkerKey = "NonGrataLastWorker"
    /// The section selected in the sidebar. Without a sidebar it stays `.home`: the section on
    /// screen is the first of `path`.
    var section: Pane = .home
    var path: [Destination] = []
    /// Whether the window has room for a sidebar: always on the Mac, by its width on iPad, never
    /// on iPhone. `RootView` keeps it current through `adaptNavigation(wide:)`.
    private(set) var isWide = false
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
            // As on iPhone, pushed on Home; where there is a sidebar the first becomes its section.
            switch defaults.string(forKey: "NonGrataDemoSection") {
            case "bans": path = [.bans]
            case "activity", "checks", "log": path = [.activity]
            case "settings": path = [.settings]
            case "devices": path = [.settings, .devices]
            case "identifier", "lookup": path = [.identifier]
            case "device":
                // The sample data is deterministic, so a throwaway demo Worker knows a blocked ref.
                if let ref = DemoWorker().sampleRef() { path = [.device(ref: ref)] }
            case "account":
                if let hash = DemoWorker().sampleUserHash() { path = [.account(hash: hash)] }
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
        #if os(macOS)
        adaptNavigation(wide: true)
        #endif
    }

    // MARK: Navigation

    /// The sections are in a sidebar. Otherwise (iPhone, a narrow iPad window, or a Worker that
    /// cannot be used yet) there is one stack and the sections are pushed on Home.
    var showsSidebar: Bool {
        isWide && currentSession?.isReady == true
    }

    /// Whether `show(_:)` has somewhere to go: Settings with any Worker (it is where one is
    /// removed), the others only with a Worker that works.
    func canShow(_ pane: Pane) -> Bool {
        guard let session = currentSession else { return false }
        return pane == .settings || session.isReady
    }

    /// Goes to a section from anywhere (the sidebar, the menu commands): selected in the sidebar,
    /// or pushed on Home where there is none. Whatever was pushed before goes away.
    func show(_ pane: Pane) {
        guard canShow(pane) else { return }
        if showsSidebar {
            section = pane
            path = []
        } else {
            path = pane.destination.map { [$0] } ?? []
        }
    }

    /// The window got room for a sidebar, or lost it (an iPad window resized, or put next to
    /// another app): the place stays the same, said the other way. Banned with a device open is
    /// `section == .bans, path == [.device]` with a sidebar and `path == [.bans, .device]` without.
    func adaptNavigation(wide: Bool) {
        let hadSidebar = showsSidebar
        isWide = wide
        if wide {
            if showsSidebar { adoptPushedSection() }
        } else {
            if hadSidebar, let destination = section.destination { path.insert(destination, at: 0) }
            section = .home
        }
    }

    /// With a sidebar a section is selected, not pushed: take it from the front of a path made
    /// for a stack. Nothing to do for a path that starts with a device or the identifier screen:
    /// those stay pushed on the section there is.
    func adoptPushedSection() {
        guard let first = path.first, let pane = Pane(first) else { return }
        section = pane
        path.removeFirst()
    }

    /// The Refresh command: the Worker's apps again, then every list that is open.
    func refresh() async {
        guard let session = currentSession, session.isReady else { return }
        await session.loadApps(force: true)
        session.noteChange()
    }

    /// Back to Home after the Worker on screen changed. With a sidebar, what was pushed on the
    /// old section goes too; without one the section is always Home and the path stays.
    private func showHome() {
        guard section != .home else { return }
        section = .home
        path = []
    }

    func reload() {
        do {
            workers = try env.workerStore.all().sorted { $0.addedAt < $1.addedAt }
            storageError = nil
        } catch {
            storageError = ErrorText.message(for: error)
        }
        // Without a choice, show the one shown last time, else the only (or first) Worker: most
        // people have one.
        let isValid: Bool
        switch selectedWorker {
        case .paired(let id): isValid = worker(id) != nil
        case .demo: isValid = isDemoActive
        case nil: isValid = false
        }
        if !isValid {
            let last = UserDefaults.standard.string(forKey: Self.lastWorkerKey).flatMap(UUID.init(uuidString:))
            let worker = workers.first { $0.id == last } ?? workers.first
            selectedWorker = worker.map { .paired($0.id) } ?? (isDemoActive ? .demo : nil)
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
        showHome()
    }

    func endDemo() {
        sessions[.demo] = nil
        isDemoActive = false
        if selectedWorker == .demo {
            selectedWorker = workers.first.map { .paired($0.id) }
            showHome()
        }
    }

    // MARK: Adding and removing

    /// Called after a claim, after approval, and after the debug token form.
    func didSave(_ worker: PairedWorker, select: Bool = true) {
        sessions[.paired(worker.id)] = nil
        reload()
        if select {
            selectedWorker = .paired(worker.id)
            showHome()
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
        UserDefaults.standard.removeObject(forKey: WorkerSession.lastAppKey(worker.id))
        if UserDefaults.standard.string(forKey: Self.lastWorkerKey) == worker.id.uuidString {
            UserDefaults.standard.removeObject(forKey: Self.lastWorkerKey)
        }
        sessions[ref] = nil
        if selectedWorker == ref {
            selectedWorker = nil
            showHome()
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
