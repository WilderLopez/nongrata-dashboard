// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// Three columns: Workers, then the selected Worker's apps and sections, then the section.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var columns: NavigationSplitViewVisibility = .all

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } content: {
            if let ref = model.selectedWorker, let session = model.session(for: ref) {
                WorkerSectionsView(ref: ref, session: session)
                    .navigationSplitViewColumnWidth(min: 240, ideal: 280)
            } else {
                ContentUnavailableView("Choose a Worker", systemImage: "server.rack",
                                       description: Text("Select a Worker in the sidebar."))
            }
        } detail: {
            NavigationStack {
                DetailView()
            }
        }
        .sheet(isPresented: $model.isAddingWorker, onDismiss: { model.incomingLink = nil }) {
            AddWorkerView(initialLink: model.incomingLink)
                .environment(model)
        }
        .alert("NonGrata", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.notice ?? "")
        }
    }
}

/// The third column: whatever the middle column selected.
private struct DetailView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let ref = model.selectedWorker, let session = model.session(for: ref) {
            if let reason = session.unusableReason {
                ContentUnavailableView("Cannot Use This Worker", systemImage: "lock.slash", description: Text(reason))
            } else if case .paired(let id) = ref, let worker = model.worker(id), worker.isKeyLost {
                NeedsPairingAgainView(worker: worker)
            } else if case .paired(let id) = ref, let worker = model.worker(id), worker.isPending {
                PendingApprovalView(worker: worker)
            } else if let route = model.route {
                RouteView(route: route, session: session)
            } else {
                ContentUnavailableView("Choose a Section", systemImage: "sidebar.squares.leading",
                                       description: Text("Pick an app and a section."))
            }
        } else {
            ContentUnavailableView("No Worker Selected", systemImage: "server.rack")
        }
    }
}

struct RouteView: View {
    let route: Route
    let session: WorkerSession

    var body: some View {
        switch route {
        case .overview(let app): OverviewView(session: session, app: app).id(route)
        case .bans(let app): BansView(session: session, app: app).id(route)
        case .lookup(let app): LookupView(session: session, app: app).id(route)
        case .checks(let app): ChecksView(session: session, app: app).id(route)
        case .log(let app): AdminLogView(session: session, app: app).id(route)
        case .devices: DevicesView(session: session)
        case .worker: WorkerInfoView(session: session)
        }
    }
}

/// The first launch, and whenever no Worker is paired.
struct EmptyStateView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("No Workers Yet", systemImage: "shield.lefthalf.filled")
        } description: {
            Text("Pair this device with your NonGrata Worker to ban, unban and inspect devices. Run pnpm ng pair on your computer to get a pairing code.")
        } actions: {
            Button("Add Worker") { model.isAddingWorker = true }
                .buttonStyle(.borderedProminent)
            Button("Try the Demo") { model.startDemo() }
                .buttonStyle(.bordered)
        }
    }
}

/// A Worker whose key no longer works: what happened, and the way out.
struct NeedsPairingAgainView: View {
    @Environment(AppModel.self) private var model
    let worker: PairedWorker
    @State private var error: String?

    var body: some View {
        ContentUnavailableView {
            Label("Needs Pairing Again", systemImage: "key.slash")
        } description: {
            Text("This device’s key for \(worker.host) no longer works. That happens when Face ID or Touch ID is set up again: the key only works with the enrollment it was made with. Remove the Worker here, revoke this device from the terminal with pnpm ng devices revoke, and pair again.")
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
    }
}
