// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// The devices paired with this Worker (admin role only), with revoke, and the Worker-wide
/// history of pairings and revocations (`GET /v1/admin/log` without `app`).
struct DevicesView: View {
    let session: WorkerSession

    @State private var devices: [AdminDevice] = []
    @State private var events = Paginator<LogEntry> { _ in Page(app: nil, items: [], nextCursor: nil) }
    @State private var reloads = 0
    @State private var error: String?
    @State private var isLoading = false
    @State private var revoking: AdminDevice?

    var body: some View {
        List {
            if let error {
                ErrorBanner(message: error) { Task { await load() } }
            }
            Section("Devices") {
                ForEach(devices) { device in
                    DeviceRow(device: device, isThisDevice: device.deviceID == session.ownDeviceID)
                        .swipeActions {
                            if !device.isRevoked {
                                Button("Revoke", role: .destructive) { revoking = device }
                            }
                        }
                        .contextMenu {
                            if !device.isRevoked {
                                Button("Revoke…", systemImage: "iphone.slash", role: .destructive) { revoking = device }
                            }
                            Button("Copy Device ID", systemImage: "doc.on.doc") { Clipboard.copy(device.deviceID) }
                        }
                }
            }
            Section("History") {
                ForEach(events.items) { entry in
                    DeviceEventRow(entry: entry, deviceName: name(of: entry.deviceID), actor: actorText(entry))
                        .onAppear { Task { await events.loadMoreIfNeeded(after: entry) } }
                }
                PaginationFooter(paginator: events)
                if events.items.isEmpty && !events.isLoading && events.lastError == nil {
                    Text("No pairings or revocations yet.").foregroundStyle(.secondary)
                }
            }
        }
        .overlay {
            if isLoading && devices.isEmpty { ProgressView() }
        }
        .navigationTitle("Devices")
        .task(id: reloads) {
            await load()
            let client = session.client
            await events.reload { try await client.deviceEvents(cursor: $0) }
        }
        .refreshable { reloads += 1 }
        .confirmationDialog(
            "Revoke \(revoking?.name ?? "")?",
            isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
            titleVisibility: .visible,
            presenting: revoking
        ) { device in
            Button("Revoke", role: .destructive) { Task { await revoke(device) } }
        } message: { device in
            if device.deviceID == session.ownDeviceID {
                Text("This is the device you are using. It will stop working with this Worker at once, and pairing it again needs the terminal.")
            } else {
                Text("Revocation is permanent. To use that device again, pair it again.")
            }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            devices = try await session.client.devices()
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = ErrorText.message(for: error)
        }
    }

    private func name(of deviceID: String?) -> String? {
        guard let deviceID else { return nil }
        return devices.first { $0.deviceID == deviceID }?.name
    }

    private func actorText(_ entry: LogEntry) -> String? {
        ActorText.describe(entry, ownDeviceID: session.ownDeviceID, name: name(of:))
    }

    private func revoke(_ device: AdminDevice) async {
        do {
            try await session.client.revoke(deviceID: device.deviceID)
            reloads += 1
        } catch {
            self.error = ErrorText.message(for: error)
        }
    }
}

private struct DeviceRow: View {
    let device: AdminDevice
    let isThisDevice: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: device.platform.symbol)
                .foregroundStyle(device.isRevoked ? .secondary : .primary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(device.name)
                        .strikethrough(device.isRevoked)
                    if isThisDevice { Badge(text: "This device", color: .blue) }
                }
                HStack(spacing: 8) {
                    Text(device.role.title)
                    if device.isRevoked {
                        Badge(text: "Revoked", color: .red)
                    } else if device.status == .pending {
                        Badge(text: "Pending", color: .orange)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if let lastUsed = device.lastUsedAt {
                    HStack(spacing: 4) {
                        Text("Last used")
                        Text(lastUsed, format: .relative(presentation: .named))
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct DeviceEventRow: View {
    let entry: LogEntry
    let deviceName: String?
    let actor: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: entry.action == .revoke ? "iphone.slash" : "link.badge.plus")
                .foregroundStyle(entry.action == .revoke ? .red : .green)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.action == .revoke ? "Device revoked" : "Device paired")
                    .font(.subheadline.weight(.medium))
                if let deviceName {
                    Text(deviceName).font(.callout)
                } else if let id = entry.deviceID {
                    CodeText(text: id)
                }
                if entry.action == .pair, let label = entry.note, !label.isEmpty {
                    Text("Label: \(label)").font(.caption).foregroundStyle(.secondary)
                }
                if let actor {
                    Text(actor).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            WhenText(date: entry.createdAt)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Who did something, from a log entry's `actor`.
enum ActorText {
    static func describe(_ entry: LogEntry, ownDeviceID: String?, name: (String?) -> String? = { _ in nil }) -> String? {
        guard let actor = entry.actor else { return nil }
        if actor == "token" { return String(localized: "By the admin token") }
        guard let id = entry.actorDeviceID else { return nil }
        if id == ownDeviceID { return String(localized: "By this device") }
        if let name = name(id) { return String(localized: "By \(name)") }
        return String(localized: "By device \(id)")
    }
}

/// The Worker's address, this device's role, and removing it from this device.
struct WorkerInfoView: View {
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
            Section("Worker") {
                LabeledContent("Address") { CodeText(text: session.client.baseURL.absoluteString) }
                if session.isDemo {
                    Text("Demo mode: sample data kept in memory. Nothing is sent anywhere.")
                        .foregroundStyle(.secondary)
                }
            }
            Section("This device") {
                if let role = session.role {
                    LabeledContent("Role") { Text(role.title) }
                } else {
                    LabeledContent("Credential") { Text("Admin token (debug builds only)") }
                }
                if let me {
                    LabeledContent("Name", value: me.name)
                    LabeledContent("Paired") { Text(me.createdAt, format: .dateTime) }
                }
                if let id = session.ownDeviceID {
                    LabeledContent("Device ID") { CodeText(text: id) }
                }
                if let error {
                    ErrorBanner(message: error)
                }
            }
            Section {
                if session.isDemo {
                    Button("End Demo", role: .destructive) { model.endDemo() }
                } else if worker != nil {
                    Button("Remove This Worker…", role: .destructive) { isConfirmingRemove = true }
                }
            } footer: {
                if !session.isDemo && session.role != nil {
                    Text("Removing revokes this device in the Worker and deletes its key from the Secure Enclave.")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("About This Worker")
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
            Text("You will be asked to confirm with Face ID, Touch ID or your passcode.")
        }
        .alert("Could Not Revoke This Device", isPresented: Binding(get: { revokeFailure != nil }, set: { if !$0 { revokeFailure = nil } })) {
            Button("Remove From This Device Only", role: .destructive) { Task { await remove(revoke: false) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(revokeFailure ?? "") If you remove it anyway, revoke it later from the terminal with pnpm ng devices revoke.")
        }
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
