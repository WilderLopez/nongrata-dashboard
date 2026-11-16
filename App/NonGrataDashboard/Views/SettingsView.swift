// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// The Worker and its apps, this device's access, the other paired devices, the Workers on this
/// device, and the way out.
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

    private var isReady: Bool {
        !session.isPending && !session.isKeyLost && session.unusableReason == nil
    }

    var body: some View {
        Form {
            Section("Worker") {
                if session.isDemo {
                    Text("Sample data. Nothing is sent anywhere.")
                        .foregroundStyle(.secondary)
                } else {
                    LabeledContent("Address") { CodeText(text: session.client.baseURL.absoluteString) }
                }
                ForEach(session.apps) { app in
                    LabeledContent(app.name) { AppModeText(app: app) }
                }
            }

            Section {
                if let me { LabeledContent("Name", value: me.name) }
                LabeledContent("Access") {
                    if let role = session.role { Text(role.title) } else { Text("Admin token (debug builds only)") }
                }
                if let error { ErrorBanner(message: error) }
                if session.canManageDevices && isReady {
                    NavigationLink(value: Destination.devices) {
                        Label("Paired Devices", systemImage: "iphone.and.arrow.forward")
                    }
                }
            } header: {
                Text("This device")
            } footer: {
                switch session.role {
                case .admin? where !session.isDemo:
                    #if os(macOS)
                    Text("Banning, unbanning and revoking a device ask for Touch ID or your password.")
                    #else
                    Text("Banning, unbanning and revoking a device ask for Face ID or Touch ID.")
                    #endif
                case .read?:
                    Text(DeviceRole.read.explanation)
                default:
                    // An admin token, or the sample data: nothing is asked.
                    EmptyView()
                }
            }

            Section("Workers") {
                if let storageError = model.storageError {
                    ErrorBanner(message: storageError) { model.reload() }
                }
                ForEach(model.workerRefs, id: \.self) { ref in
                    Button {
                        model.selectedWorker = ref
                    } label: {
                        WorkerRow(ref: ref, isSelected: model.selectedWorker == ref)
                    }
                    .buttonStyle(.plain)
                }
                Button("Connect a Worker…", systemImage: Self.connectSymbol) { model.isAddingWorker = true }
                if !model.isDemoActive {
                    Button("Explore Sample Data", systemImage: "tray.full") { model.startDemo() }
                }
            }

            Section {
                if session.isDemo {
                    Button("Exit Sample Data", role: .destructive) { model.endDemo() }
                } else if worker != nil {
                    Button("Remove This Worker…", role: .destructive) { isConfirmingRemove = true }
                }
            }

            Section {
                LabeledContent("Version", value: Self.version)
                Link("NonGrata on GitHub", destination: URL(string: "https://github.com/WilderLopez/nongrata")!)
            } footer: {
                Text("This app talks only to your Worker. No account, no analytics.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .task {
            guard session.role != nil, isReady else { return }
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
            Text("This device is revoked in the Worker and its key is deleted. To use it again, pair again.")
        }
        .alert("Could Not Revoke This Device", isPresented: Binding(get: { revokeFailure != nil }, set: { if !$0 { revokeFailure = nil } })) {
            Button("Remove From This Device Only", role: .destructive) { Task { await remove(revoke: false) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(revokeFailure ?? "") If you remove it anyway, revoke it later from the terminal with pnpm ng devices revoke.")
        }
    }

    /// A Mac has no camera to scan the code with.
    static var connectSymbol: String {
        #if os(macOS)
        "plus"
        #else
        "qrcode.viewfinder"
        #endif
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

/// An app's mode in a word or two, and a missing DeviceCheck key. What needs attention gets
/// an orange icon, not orange text: the words stay readable.
private struct AppModeText: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let app: AppEntry

    var body: some View {
        // At the accessibility sizes the row puts its value under the name, aligned leading.
        VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
            switch app.enforce {
            case true?: Text("Blocking on")
            case false?: flagged(Text("Blocking off"), systemImage: "eye.fill")
            case nil: Text("Unknown")
            }
            if app.devicecheck == false {
                flagged(Text("DeviceCheck not set up"), systemImage: "exclamationmark.triangle.fill").font(.caption)
            }
        }
    }

    private func flagged(_ text: Text, systemImage: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage).foregroundStyle(.orange).accessibilityHidden(true)
            text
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
                    if let subtitle {
                        subtitle
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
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
        guard let worker else { return "tray.full" }
        return worker.isKeyLost ? "key.slash" : worker.isPending ? "hourglass" : "server.rack"
    }

    /// Only the states that need attention.
    private var subtitle: Text? {
        guard let worker else { return nil }
        if worker.isKeyLost { return Text("Needs pairing again").foregroundStyle(.red) }
        if worker.isPending { return Text("Waiting for approval").foregroundStyle(.orange) }
        if worker.role == nil { return Text("Admin token (debug)") }
        return nil
    }
}
