// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// The Worker, this device's access to it, the other paired devices, and the way out.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    let session: WorkerSession

    @State private var me: DeviceInfo?
    @State private var error: String?
    @State private var isConfirmingRemove = false
    @State private var revokeFailure: String?

    private var worker: PairedWorker? {
        session.workerID.flatMap(model.worker)
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Address") { CodeText(text: session.client.baseURL.absoluteString) }
                if session.isDemo {
                    Text("Demo mode: sample data kept in memory. Nothing is sent anywhere.")
                        .foregroundStyle(.secondary)
                }
                if !session.apps.isEmpty {
                    LabeledContent("Apps") {
                        Text(session.apps.map(\.name).joined(separator: ", "))
                            .multilineTextAlignment(.trailing)
                    }
                }
                NavigationLink(value: Destination.workers) {
                    LabeledContent("Workers on this device") { Text(model.workerRefs.count.formatted()) }
                }
            } header: {
                Text("Worker")
            }

            Section {
                if let role = session.role {
                    LabeledContent("Access") {
                        VStack(alignment: .trailing) {
                            Text(role.title)
                            Text(role.explanation).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    LabeledContent("Access") { Text("Admin token (debug builds only)") }
                }
                if let me {
                    LabeledContent("Name", value: me.name)
                    LabeledContent("Paired") { Text(me.createdAt, format: .dateTime.day().month().year()) }
                }
                if let error {
                    ErrorBanner(message: error)
                }
            } header: {
                Text("This device")
            } footer: {
                if session.role != nil {
                    Text("Requests are signed with a key in this device’s Secure Enclave. Face ID or Touch ID is asked before every ban, unban or revoke.")
                }
            }

            if session.canManageDevices && !session.isPending && !session.isKeyLost && session.unusableReason == nil {
                Section {
                    NavigationLink(value: Destination.devices) {
                        Label("Paired Devices", systemImage: "iphone.and.arrow.forward")
                    }
                } footer: {
                    Text("Every phone, tablet and Mac that can administer this Worker, and the history of pairings.")
                }
            }

            Section {
                if session.isDemo {
                    Button("End Demo") { model.endDemo() }
                } else if worker != nil {
                    Button("Remove This Worker…", role: .destructive) { isConfirmingRemove = true }
                }
            } footer: {
                if !session.isDemo && session.role != nil {
                    Text("Removing revokes this device in the Worker and deletes its key. To use the Worker again, pair again from the terminal.")
                }
            }

            Section {
                LabeledContent("Version", value: Self.version)
                Link("NonGrata on GitHub", destination: URL(string: "https://github.com/WilderLopez/nongrata")!)
            } header: {
                Text("About")
            } footer: {
                Text("NonGrata Dashboard talks only to your Worker. No account, no server of ours, no analytics.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .task {
            guard session.role != nil, !session.isPending, session.unusableReason == nil else { return }
            do {
                me = try await session.client.me()
            } catch is CancellationError {
            } catch {
                self.error = ErrorText.message(for: error)
            }
        }
        .confirmationDialog("Remove \(session.title)?", isPresented: $isConfirmingRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { Task { await remove(revoke: true) } }
        } message: {
            Text("You will confirm with Face ID, Touch ID or your passcode.")
        }
        .alert("Could Not Revoke This Device", isPresented: Binding(get: { revokeFailure != nil }, set: { if !$0 { revokeFailure = nil } })) {
            Button("Remove From This Device Only", role: .destructive) { Task { await remove(revoke: false) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(revokeFailure ?? "") If you remove it anyway, revoke it later from the terminal with pnpm ng devices revoke.")
        }
    }

    private static var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short) (\(build))"
    }

    private func remove(revoke: Bool) async {
        guard let worker else { return }
        do {
            try await model.remove(worker, revoke: revoke && worker.role != nil)
        } catch {
            revokeFailure = ErrorText.message(for: error)
        }
    }
}

/// The Workers paired with this device: switch, add, remove.
struct WorkersView: View {
    @Environment(AppModel.self) private var model
    @State private var removing: PairedWorker?
    @State private var error: String?

    var body: some View {
        @Bindable var model = model
        List {
            if let storageError = model.storageError {
                ErrorBanner(message: storageError) { model.reload() }
            }
            Section {
                ForEach(model.workerRefs, id: \.self) { ref in
                    Button {
                        model.selectedWorker = ref
                    } label: {
                        WorkerRow(ref: ref, isSelected: model.selectedWorker == ref)
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        if case .paired(let id) = ref, let worker = model.worker(id) {
                            Button("Remove", role: .destructive) { removing = worker }
                        } else if ref == .demo {
                            Button("End Demo", role: .destructive) { model.endDemo() }
                        }
                    }
                }
            } footer: {
                Text("Most people have one Worker. A second one is useful for a separate deployment, for example a staging Worker.")
            }
            Section {
                Button("Add a Worker…", systemImage: "qrcode.viewfinder") { model.isAddingWorker = true }
                if !model.isDemoActive {
                    Button("Try the Demo", systemImage: "theatermasks") { model.startDemo() }
                }
            }
            if let error {
                Section { ErrorBanner(message: error) }
            }
        }
        .navigationTitle("Workers")
        .confirmationDialog("Remove \(removing?.host ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { worker in
            Button("Remove", role: .destructive) {
                Task {
                    do {
                        try await model.remove(worker, revoke: worker.role != nil)
                    } catch {
                        self.error = ErrorText.message(for: error)
                    }
                }
            }
        } message: { _ in
            Text("This device is revoked in the Worker and its key is deleted. You will confirm with Face ID, Touch ID or your passcode.")
        }
    }
}

private struct WorkerRow: View {
    @Environment(AppModel.self) private var model
    let ref: WorkerRef
    let isSelected: Bool

    var body: some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.title(of: ref))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    subtitle
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: symbol)
            }
            Spacer()
            if isSelected {
                Image(systemName: "checkmark")
                    .foregroundStyle(.tint)
                    .accessibilityLabel("Selected")
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var worker: PairedWorker? {
        if case .paired(let id) = ref { return model.worker(id) }
        return nil
    }

    private var symbol: String {
        guard let worker else { return "theatermasks" }
        return worker.isKeyLost ? "key.slash" : worker.isPending ? "hourglass" : "server.rack"
    }

    @ViewBuilder
    private var subtitle: some View {
        if let worker {
            if worker.isKeyLost {
                Text("Needs pairing again").foregroundStyle(.red)
            } else if worker.isPending {
                Text("Waiting for approval").foregroundStyle(.orange)
            } else if let role = worker.role {
                Text(role.title)
            } else {
                Text("Admin token (debug)")
            }
        } else {
            Text("Sample data, nothing is sent")
        }
    }
}
