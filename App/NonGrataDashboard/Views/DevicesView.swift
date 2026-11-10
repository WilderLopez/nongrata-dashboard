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

    private var active: [AdminDevice] { devices.filter { !$0.isRevoked } }
    private var revoked: [AdminDevice] { devices.filter(\.isRevoked) }

    var body: some View {
        List {
            if let error {
                ErrorBanner(message: error) { Task { await load() } }
            }
            Section {
                ForEach(active) { device in
                    DeviceRow(device: device, isThisDevice: device.deviceID == session.ownDeviceID)
                        .swipeActions {
                            Button("Revoke", role: .destructive) { revoking = device }
                        }
                        .contextMenu {
                            Button("Revoke…", systemImage: "iphone.slash", role: .destructive) { revoking = device }
                        }
                }
            } header: {
                Text("Can administer this Worker")
            } footer: {
                Text("To add a device, run pnpm ng pair on your computer and scan the code with it. Swipe a device to revoke it.")
            }
            if !revoked.isEmpty {
                Section("Revoked") {
                    ForEach(revoked) { device in
                        DeviceRow(device: device, isThisDevice: device.deviceID == session.ownDeviceID)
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
        .navigationTitle("Paired Devices")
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
                Text("This is the device you are using. It stops working with this Worker at once; pairing it again needs the terminal. You will confirm with Face ID, Touch ID or your passcode.")
            } else {
                Text("That device loses access at once. To use it again, pair it again. You will confirm with Face ID, Touch ID or your passcode.")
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
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: device.platform.symbol)
                .foregroundStyle(device.isRevoked ? .tertiary : .secondary)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(device.name)
                        .fontWeight(.medium)
                        .foregroundStyle(device.isRevoked ? .secondary : .primary)
                    if isThisDevice { Badge(text: "This device", color: .blue) }
                }
                HStack(spacing: 6) {
                    Text(device.role.title)
                    if device.status == .pending && !device.isRevoked {
                        Badge(text: "Waiting for approval", color: .orange)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if let revokedAt = device.revokedAt {
                    HStack(spacing: 4) {
                        Text("Revoked")
                        Text(revokedAt, format: .relative(presentation: .named))
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else if let lastUsed = device.lastUsedAt {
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
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: entry.action == .revoke ? "iphone.slash" : "link.badge.plus")
                .foregroundStyle(entry.action == .revoke ? .red : .green)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(entry.action == .revoke ? "Revoked" : "Paired").fontWeight(.medium)
                    if let subject = deviceName ?? (entry.action == .pair ? entry.note : nil) {
                        Text(verbatim: subject).foregroundStyle(.secondary)
                    }
                }
                if let actor {
                    Text(actor).font(.caption).foregroundStyle(.tertiary)
                }
            }
            Spacer()
            WhenText(date: entry.createdAt)
        }
        .accessibilityElement(children: .combine)
    }
}
