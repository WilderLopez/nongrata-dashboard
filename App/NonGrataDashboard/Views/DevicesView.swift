// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// The devices paired with this Worker (admin role only), with revoke, and the Worker-wide
/// history of pairings and revocations (`GET /v1/admin/log` without `app`).
struct DevicesView: View {
    @Environment(AppModel.self) private var model
    let session: WorkerSession

    @State private var devices: [AdminDevice] = []
    @State private var events = Paginator<LogEntry> { _ in Page(app: nil, items: [], nextCursor: nil) }
    @State private var reloads = 0
    @State private var error: String?
    @State private var isLoading = false
    @State private var revoking: AdminDevice?

    private struct ReloadKey: Hashable {
        var reloads: Int
        var change: Int
    }

    private var active: [AdminDevice] { devices.filter { !$0.isRevoked } }
    private var revoked: [AdminDevice] { devices.filter(\.isRevoked) }

    var body: some View {
        List {
            if let error {
                ErrorBanner(message: error) { Task { await load() } }
            }
            Section {
                ForEach(active) { device in
                    // Revoking is in sight, for a lost phone; the swipe and the context menu stay.
                    HStack {
                        DeviceRow(device: device, isThisDevice: device.deviceID == session.ownDeviceID)
                        Menu {
                            revokeButton(device)
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .imageScale(.large)
                        }
                        .menuStyle(.button)
                        .buttonStyle(.borderless)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .accessibilityLabel("More")
                    }
                    .swipeActions {
                        Button("Revoke", role: .destructive) { revoking = device }
                    }
                    .contextMenu { revokeButton(device) }
                }
            } header: {
                Text("Have access to this Worker")
            } footer: {
                Text("To add one, run pnpm ng pair on your computer and open its code or link on the new device. To remove one, revoke it.").listFooter()
            }
            if !revoked.isEmpty {
                Section(String(localized: "Revoked (section)", defaultValue: "Revoked", comment: "Header of the list of revoked devices")) {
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
                if events.isKnownEmpty {
                    Text("No pairings or revocations yet.").foregroundStyle(.secondary)
                }
            }
        }
        .overlay {
            if isLoading && devices.isEmpty { ProgressView() }
        }
        .navigationTitle("Paired Devices")
        #if os(iOS)
        // Large, the Spanish title does not fit a narrow iPhone.
        .navigationBarTitleDisplayMode(.inline)
        #endif
        // The Refresh command bumps the session's count, like a ban or an unban does.
        .task(id: ReloadKey(reloads: reloads, change: session.changeCount)) {
            await load()
            let client = session.client
            await events.load(ReloadKey(reloads: reloads, change: session.changeCount)) { try await client.deviceEvents(cursor: $0) }
        }
        .refreshes { reloads += 1 }
        .confirmationDialog(
            "Revoke \(revoking?.name ?? "")?",
            isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
            titleVisibility: .visible,
            presenting: revoking
        ) { device in
            Button("Revoke", role: .destructive) { Task { await revoke(device) } }
        } message: { device in
            if device.deviceID == session.ownDeviceID {
                Text("This is the device you are using. It stops working with this Worker at once; pairing it again needs the terminal.")
            } else {
                Text("That device loses access at once. To use it again, pair it again.")
            }
        }
    }

    private func revokeButton(_ device: AdminDevice) -> some View {
        Button("Revoke…", systemImage: "iphone.slash", role: .destructive) { revoking = device }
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
            if device.deviceID == session.ownDeviceID, let worker = session.workerID.flatMap(model.worker) {
                // Revoking this device is leaving the Worker: its key and entry go too, instead
                // of staying behind to fail every request.
                try await model.remove(worker, revoke: true)
                return
            }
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
                // The badge goes under the name when both do not fit: next to it, it would
                // squeeze the name into a column.
                ViewThatFits(in: .horizontal) {
                    HStack { name; thisDeviceBadge }
                    VStack(alignment: .leading, spacing: 3) { name; thisDeviceBadge }
                }
                status
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        Text(device.name)
            .fontWeight(.medium)
            .foregroundStyle(device.isRevoked ? .secondary : .primary)
    }

    @ViewBuilder
    private var thisDeviceBadge: some View {
        if isThisDevice { Badge(text: "This device", color: .blue) }
    }

    /// The role and the latest use or the revocation, as one text so it wraps like a sentence.
    @ViewBuilder
    private var status: some View {
        let role = Text(device.role.title)
        if let revokedAt = device.revokedAt {
            Text("\(role) · Revoked \(Text(revokedAt, format: .relative(presentation: .named)))")
        } else if device.status == .pending {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) { role; Badge(text: "Waiting for approval", color: .orange) }
                VStack(alignment: .leading, spacing: 3) { role; Badge(text: "Waiting for approval", color: .orange) }
            }
        } else if let lastUsed = device.lastUsedAt {
            Text("\(role) · Last used \(Text(lastUsed, format: .relative(presentation: .named)))")
        } else {
            role
        }
    }
}

private struct DeviceEventRow: View {
    let entry: LogEntry
    let deviceName: String?
    let actor: String?

    var body: some View {
        DatedRow(date: entry.createdAt) {
            Image(systemName: entry.action == .revoke ? "iphone.slash" : "link.badge.plus")
                .foregroundStyle(entry.action == .revoke ? .red : .green)
                .accessibilityHidden(true)
        } content: {
            title
            if let actor {
                Text(actor).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "Revoked Old iPhone", as one text so it reads as a sentence and wraps like one.
    private var title: Text {
        guard let subject = deviceName ?? (entry.action == .pair ? entry.note : nil) else {
            return Text(entry.action == .revoke ? "Device revoked" : "Device paired").fontWeight(.medium)
        }
        let name = Text(verbatim: subject).foregroundStyle(.secondary).fontWeight(.regular)
        return (entry.action == .revoke ? Text("Revoked \(name)") : Text("Paired \(name)")).fontWeight(.medium)
    }
}
