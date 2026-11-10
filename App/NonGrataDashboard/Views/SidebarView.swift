// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// The first column: every paired Worker, and the demo when it is on.
struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selectedWorker) {
            if let error = model.storageError {
                ErrorBanner(message: error) { model.reload() }
            }
            if !model.workers.isEmpty {
                Section("Workers") {
                    ForEach(model.workers) { worker in
                        WorkerRow(worker: worker)
                            .tag(WorkerRef.paired(worker.id))
                    }
                }
            }
            if model.isDemoActive {
                Section("Demo") {
                    Label {
                        VStack(alignment: .leading) {
                            Text("Demo Worker")
                            Text("Sample data, nothing is sent")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "theatermasks")
                    }
                    .tag(WorkerRef.demo)
                    .contextMenu {
                        Button("End Demo", role: .destructive) { model.endDemo() }
                    }
                }
            }
        }
        .navigationTitle("NonGrata")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Add Worker…", systemImage: "qrcode.viewfinder") { model.isAddingWorker = true }
                    if model.isDemoActive {
                        Button("End Demo", systemImage: "xmark.circle") { model.endDemo() }
                    } else {
                        Button("Try the Demo", systemImage: "theatermasks") { model.startDemo() }
                    }
                } label: {
                    Label("Add", systemImage: "plus")
                }
            }
        }
        .overlay {
            if model.workers.isEmpty && !model.isDemoActive && model.storageError == nil {
                EmptyStateView()
            }
        }
    }
}

private struct WorkerRow: View {
    let worker: PairedWorker

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(worker.host)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    if worker.isKeyLost {
                        Badge(text: "Needs pairing again", color: .red)
                    } else if worker.isPending {
                        Badge(text: "Waiting for approval", color: .orange)
                    } else if let role = worker.role {
                        Text(role.title)
                    } else {
                        Text("Admin token (debug)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: worker.isKeyLost ? "key.slash" : worker.isPending ? "hourglass" : "server.rack")
        }
        .accessibilityElement(children: .combine)
    }
}
