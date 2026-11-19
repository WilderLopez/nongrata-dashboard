// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// On iPhone, one navigation stack rooted at Home. On iPad in a wide window and on the Mac, a
/// short sidebar (Home, Banned, Activity, Settings) and the same screens as detail.
struct RootView: View {
    @Environment(AppModel.self) private var model
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    private var usesSidebar: Bool {
        #if os(macOS)
        true
        #else
        sizeClass == .regular
        #endif
    }

    var body: some View {
        @Bindable var model = model
        Group {
            if usesSidebar && model.currentSession?.isReady == true {
                SplitLayout()
            } else {
                StackLayout()
            }
        }
        .environment(\.usesSidebar, usesSidebar && model.currentSession?.isReady == true)
        // An iPad window that gets or loses the room for a sidebar keeps its place. Without an
        // animation: nothing is pushed, the same screen is drawn in the other layout.
        .onChange(of: usesSidebar, initial: true) {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { model.adaptNavigation(wide: usesSidebar) }
        }
        .sheet(isPresented: $model.isAddingWorker, onDismiss: { model.incomingLink = nil }) {
            #if DEBUG
            PairingView(initialLink: model.incomingLink, demoPending: model.demoPairing)
                .environment(model)
            #else
            PairingView(initialLink: model.incomingLink)
                .environment(model)
            #endif
        }
        .alert("Not Paired", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.notice ?? "")
        }
    }
}

private struct StackLayout: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            WorkerRoot(section: .home)
                .navigationDestination(for: Destination.self) { DestinationView(destination: $0) }
        }
    }
}

private struct SplitLayout: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            NavigationStack(path: $model.path) {
                WorkerRoot(section: model.section)
                    .navigationDestination(for: Destination.self) { DestinationView(destination: $0) }
            }
        }
        // A path made for the stack (the launch arguments, Settings pushed on a Worker that was
        // not usable yet) starts with the section.
        .onAppear { model.adoptPushedSection() }
    }
}

private struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // iOS wants an optional selection; a tap outside the rows must not clear it. Choosing a
        // section drops what was pushed on the one before.
        let selection = Binding<Pane?>(get: { model.section }, set: { if let pane = $0 { model.show(pane) } })
        let title = model.currentSession?.title ?? "NonGrata"
        List(selection: selection) {
            if let session = model.currentSession, session.hasSeveralApps {
                // In sight, not only under the title: it says which app Banned and Activity are of.
                AppPicker(session: session)
            }
            #if os(macOS)
            // A Mac sidebar draws no navigation title: the Worker's name heads the sections.
            Section {
                sections
            } header: {
                Text(verbatim: title)
            }
            #else
            sections
            #endif
        }
        .navigationTitle(title)
    }

    @ViewBuilder
    private var sections: some View {
        Label("Home", systemImage: "house").tag(Pane.home)
        Label("Banned", systemImage: "nosign").tag(Pane.bans)
        Label("Activity", systemImage: "clock.arrow.circlepath").tag(Pane.activity)
        Label("Settings", systemImage: "gearshape").tag(Pane.settings)
    }
}

/// The current Worker's screen for a section, or the state that stops it: nothing paired, a
/// pairing waiting for approval, a key that stopped working, a token Worker in a release build.
private struct WorkerRoot: View {
    @Environment(AppModel.self) private var model
    let section: Pane

    var body: some View {
        if let ref = model.selectedWorker, let session = model.session(for: ref) {
            Group {
                if let reason = session.unusableReason {
                    ContentUnavailableView("Cannot Use This Worker", systemImage: "lock.slash", description: Text(reason))
                        .toolbar { SettingsToolbar() }
                } else if case .paired(let id) = ref, let worker = model.worker(id), worker.isKeyLost {
                    NeedsPairingAgainView(worker: worker)
                        .toolbar { SettingsToolbar() }
                } else if case .paired(let id) = ref, let worker = model.worker(id), worker.isPending {
                    PendingApprovalView(worker: worker)
                        .toolbar { SettingsToolbar() }
                } else {
                    switch section {
                    case .home: HomeView(session: session)
                    case .bans: BansView(session: session)
                    case .activity: ActivityView(session: session)
                    case .settings: SettingsView(session: session)
                    }
                }
            }
            // Another Worker is another screen: nothing loaded or typed for one shows under the next.
            .id(ObjectIdentifier(session))
            .task(id: ObjectIdentifier(session)) { await session.loadApps() }
        } else {
            WelcomeView()
        }
    }
}

/// A way to Settings (to remove or switch Workers) from the screens that replace Home.
private struct SettingsToolbar: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            NavigationLink(value: Destination.settings) {
                Label("Settings", systemImage: "gearshape")
            }
        }
    }
}

private struct DestinationView: View {
    @Environment(AppModel.self) private var model
    let destination: Destination

    var body: some View {
        if let session = model.currentSession {
            switch destination {
            case .bans: BansView(session: session)
            case .activity: ActivityView(session: session)
            case .settings: SettingsView(session: session)
            case .device(let ref, let installHash): DeviceView(session: session, ref: ref, installHash: installHash)
            case .identifier: IdentifierView(session: session)
            case .account(let hash): IdentifierView(session: session, account: hash)
            case .devices: DevicesView(session: session)
            }
        } else {
            WelcomeView()
        }
    }
}

extension WorkerSession {
    /// Whether the normal screens can show: not pending, not with a lost key, usable.
    var isReady: Bool {
        !isPending && !isKeyLost && unusableReason == nil
    }
}

// MARK: - States

/// The first launch, and whenever no Worker is paired.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("NonGrata", systemImage: "shield.lefthalf.filled")
        } description: {
            Text("Find a banned device by its support code and unban it. Or ban one.")
            Text("To connect, you need a NonGrata Worker and a pairing code from whoever runs it.")
                .font(.footnote)
        } actions: {
            Button("Connect Your Worker", systemImage: SettingsView.connectSymbol) { model.isAddingWorker = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            Button("Explore Sample Data") { model.startDemo() }
            if let error = model.storageError {
                ErrorBanner(message: error) { model.reload() }
            }
        }
        .navigationTitle(Text(verbatim: ""))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// A Worker whose key no longer works: what happened, and the way out.
struct NeedsPairingAgainView: View {
    @Environment(AppModel.self) private var model
    let worker: PairedWorker
    @State private var error: String?

    var body: some View {
        ContentUnavailableView {
            Label("Pair Again", systemImage: "key.slash")
        } description: {
            Text("This device’s key for \(worker.host) stopped working, usually because Face ID or Touch ID was set up again. Remove it and pair again with pnpm ng pair.")
        } actions: {
            Button("Remove and Pair Again") {
                Task {
                    do {
                        try await model.remove(worker, revoke: false)
                        model.isAddingWorker = true
                    } catch {
                        self.error = ErrorText.message(for: error)
                    }
                }
            }
            .buttonStyle(.borderedProminent)
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle(worker.host)
    }
}
