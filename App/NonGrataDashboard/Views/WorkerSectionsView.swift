// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// The middle column: the Worker's apps, each with its sections, then the Worker itself.
struct WorkerSectionsView: View {
    @Environment(AppModel.self) private var model
    let ref: WorkerRef
    let session: WorkerSession

    var body: some View {
        @Bindable var model = model
        List(selection: $model.route) {
            if session.isKeyLost {
                Section {
                    Label("Needs pairing again", systemImage: "key.slash")
                        .foregroundStyle(.red)
                }
            } else if session.isPending {
                Section {
                    Label("Waiting for approval", systemImage: "hourglass")
                        .foregroundStyle(.orange)
                }
            } else if let reason = session.unusableReason {
                Section { Text(reason).foregroundStyle(.secondary) }
            } else {
                appsContent
            }
            Section("Worker") {
                if session.canManageDevices && !session.isPending && !session.isKeyLost && session.unusableReason == nil {
                    Label("Devices", systemImage: "iphone.and.arrow.forward").tag(Route.devices)
                }
                Label("About This Worker", systemImage: "info.circle").tag(Route.worker)
            }
        }
        .navigationTitle(session.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: ObjectIdentifier(session)) { await session.loadApps() }
        .refreshable { await session.loadApps(force: true) }
    }

    @ViewBuilder
    private var appsContent: some View {
        if session.apps.isEmpty && (session.appsState == .idle || session.appsState == .loading) {
            Section {
                HStack {
                    ProgressView()
                    Text("Loading apps…").foregroundStyle(.secondary)
                }
            }
        } else if case .failed(let message) = session.appsState {
            Section {
                ErrorBanner(message: message) { Task { await session.loadApps(force: true) } }
            }
        } else {
            if session.apps.isEmpty {
                Section {
                    Text("This Worker has no apps configured.").foregroundStyle(.secondary)
                }
            }
            ForEach(session.apps) { app in
                Section {
                    Label("Overview", systemImage: "gauge.with.dots.needle.33percent").tag(Route.overview(app: app.name))
                    Label("Bans", systemImage: "nosign").tag(Route.bans(app: app.name))
                    Label("Look Up", systemImage: "magnifyingglass").tag(Route.lookup(app: app.name))
                    Label("Checks", systemImage: "checklist").tag(Route.checks(app: app.name))
                    Label("Admin Log", systemImage: "clock.arrow.circlepath").tag(Route.log(app: app.name))
                } header: {
                    HStack {
                        Text(app.name)
                        if app.enforce == false {
                            Badge(text: "Observation", color: .orange)
                        }
                    }
                }
            }
        }
    }
}
