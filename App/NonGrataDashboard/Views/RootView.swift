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
        .sheet(isPresented: $model.isAddingWorker, onDismiss: { model.incomingLink = nil }) {
            #if DEBUG
            PairingView(initialLink: model.incomingLink, demoPending: model.demoPairing)
                .environment(model)
            #else
            PairingView(initialLink: model.incomingLink)
                .environment(model)
            #endif
        }
        .alert("NonGrata", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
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
        .onAppear { model.trimPathForSidebar() }
    }
}

private struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // iOS wants an optional selection; a tap outside the rows must not clear it.
        let selection = Binding<Pane?>(get: { model.section }, set: { if let pane = $0 { model.section = pane } })
        List(selection: selection) {
            if model.workerRefs.count > 1 {
                Section { WorkerPickerRow() }
            }
            Section {
                Label("Home", systemImage: "house").tag(Pane.home)
                Label("Banned", systemImage: "nosign").tag(Pane.bans)
                Label("Activity", systemImage: "clock.arrow.circlepath").tag(Pane.activity)
                Label("Settings", systemImage: "gearshape").tag(Pane.settings)
            }
        }
        .navigationTitle(model.currentSession.map { $0.isDemo ? String(localized: "Demo") : $0.title } ?? "NonGrata")
        .onChange(of: model.section) { model.path = [] }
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
            case .device(let ref): DeviceView(session: session, ref: ref)
            case .identifier: IdentifierView(session: session)
            case .devices: DevicesView(session: session)
            case .workers: WorkersView()
            }
        } else {
            WorkersView()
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
        ScrollView {
            VStack(spacing: 28) {
                Spacer(minLength: 40)
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 64))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(spacing: 8) {
                    Text("NonGrata")
                        .font(.largeTitle.weight(.bold))
                    Text("Look up a blocked user by their support code, unban them, or ban someone. From your phone, signed with Face ID.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: 420)
                VStack(spacing: 12) {
                    Button {
                        model.isAddingWorker = true
                    } label: {
                        Label("Connect Your Worker", systemImage: "qrcode.viewfinder")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    Button {
                        model.startDemo()
                    } label: {
                        Text("Try the Demo")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                .frame(maxWidth: 360)
                Text("Connecting takes a minute: run pnpm ng pair on your computer and scan the code it shows.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
                if let error = model.storageError {
                    ErrorBanner(message: error) { model.reload() }
                        .frame(maxWidth: 360)
                }
            }
            .padding()
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(Text(verbatim: ""))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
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
            Text("This device’s key for \(worker.host) stopped working. That happens when Face ID or Touch ID is set up again, because the key is tied to it. Pair again from the terminal with pnpm ng pair; revoke the old entry with pnpm ng devices revoke.")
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
