// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// What happened lately in the current app: the devices that were blocked, every check, and the
/// bans and unbans administrators made.
struct ActivityView: View {
    let session: WorkerSession

    private enum Mode: Hashable, CaseIterable {
        case blocked, checks, changes

        var title: LocalizedStringKey {
            switch self {
            case .blocked: "Blocked"
            case .checks: "All checks"
            case .changes: "Changes"
            }
        }
    }

    @State private var mode: Mode = .blocked
    @State private var checks = Paginator<Check> { _ in Page(app: "", items: [], nextCursor: nil) }
    @State private var changes = Paginator<LogEntry> { _ in Page(app: "", items: [], nextCursor: nil) }

    private var app: String? { session.currentApp?.name }

    private struct LoadKey: Hashable {
        var app: String?
        var mode: Mode
        var change: Int
    }

    var body: some View {
        List {
            Section {
                Picker("Show", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            Section {
                switch mode {
                case .blocked:
                    let devices = checks.items.groupedByDevice()
                    ForEach(devices) { device in
                        Group {
                            if let ref = device.latest.ref {
                                NavigationLink(value: Destination.device(ref: ref)) { CheckRow(check: device.latest, count: device.count) }
                            } else {
                                CheckRow(check: device.latest)
                            }
                        }
                        .onAppear {
                            guard device.id == devices.last?.id, let last = checks.items.last else { return }
                            Task { await checks.loadMoreIfNeeded(after: last) }
                        }
                    }
                    PaginationFooter(paginator: checks)
                case .checks:
                    ForEach(checks.items) { check in
                        if let ref = check.ref {
                            NavigationLink(value: Destination.device(ref: ref)) { CheckRow(check: check) }
                                .onAppear { Task { await checks.loadMoreIfNeeded(after: check) } }
                        } else {
                            CheckRow(check: check)
                        }
                    }
                    PaginationFooter(paginator: checks)
                case .changes:
                    ForEach(changes.items) { entry in
                        ChangeRow(entry: entry, ownDeviceID: session.ownDeviceID)
                            .onAppear { Task { await changes.loadMoreIfNeeded(after: entry) } }
                    }
                    PaginationFooter(paginator: changes)
                }
            } footer: {
                footer
            }
        }
        .overlay { emptyState }
        .navigationTitle(session.hasSeveralApps && session.currentApp != nil
                         ? String(localized: "Activity · \(session.currentApp!.name)") : String(localized: "Activity"))
        .appSwitcher(session)
        .task(id: LoadKey(app: app, mode: mode, change: session.changeCount)) {
            guard let app else { return }
            let client = session.client
            switch mode {
            case .blocked: await checks.reload { try await client.checks(app: app, blocked: true, cursor: $0) }
            case .checks: await checks.reload { try await client.checks(app: app, cursor: $0) }
            case .changes: await changes.reload { try await client.log(app: app, cursor: $0) }
            }
        }
        .refreshable {
            switch mode {
            case .blocked, .checks: await checks.reload()
            case .changes: await changes.reload()
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        switch mode {
        case .blocked where session.currentApp?.enforce == false:
            Text("In observation mode these devices were let in. This is what blocking would have stopped. The Worker keeps checks for 30 days.")
        case .blocked:
            Text("One row per device, with its latest blocked check. The Worker keeps checks for 30 days.")
        case .checks:
            Text("Every time the app opens it asks the Worker whether the device may continue. The Worker keeps these checks for 30 days.")
        case .changes:
            Text("Bans and unbans made by administrators. Pairings and revocations of devices are in Settings.")
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        switch mode {
        case .blocked where checks.items.isEmpty && !checks.isLoading && checks.lastError == nil:
            ContentUnavailableView("Nothing Blocked", systemImage: "checkmark.circle",
                                   description: Text("No device was blocked in the last 30 days."))
        case .checks where checks.items.isEmpty && !checks.isLoading && checks.lastError == nil:
            ContentUnavailableView("No Checks Yet", systemImage: "clock",
                                   description: Text("No device has opened the app in the last 30 days."))
        case .changes where changes.items.isEmpty && !changes.isLoading && changes.lastError == nil:
            ContentUnavailableView("No Changes Yet", systemImage: "pencil.slash",
                                   description: Text("Bans and unbans will be listed here."))
        default:
            EmptyView()
        }
    }
}

/// One ban or unban made by an administrator, in plain words.
private struct ChangeRow: View {
    let entry: LogEntry
    let ownDeviceID: String?

    private var symbol: String {
        switch entry.action {
        case .ban: "nosign"
        case .unban: "lock.open"
        case .pair: "link.badge.plus"
        case .revoke: "iphone.slash"
        case .other: "questionmark.circle"
        }
    }

    private var title: Text {
        switch entry.action {
        case .ban:
            if let kind = entry.kind { return Text("Banned \(Text(kind.title).foregroundStyle(.secondary))") }
            return Text("Banned")
        case .unban:
            if entry.ref != nil { return Text("Unbanned a device") }
            if let kind = entry.kind { return Text("Unbanned \(Text(kind.title).foregroundStyle(.secondary))") }
            return Text("Unbanned")
        case .pair: return Text("Device paired")
        case .revoke: return Text("Device revoked")
        case .other(let raw): return Text(verbatim: raw)
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(entry.action == .ban ? .red : .green)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                title.fontWeight(.medium)
                if let ref = entry.ref {
                    SupportCodeText(ref: ref, font: .system(.subheadline, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                if let note = entry.note, !note.isEmpty {
                    Text(note).font(.subheadline)
                }
                HStack(spacing: 6) {
                    if let actor = ActorText.describe(entry, ownDeviceID: ownDeviceID) {
                        Text(actor)
                    }
                    if let hash = entry.hash {
                        Text(verbatim: "\(hash.prefix(12))…")
                            .font(.system(.caption, design: .monospaced))
                    }
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
            }
            Spacer()
            WhenText(date: entry.createdAt)
        }
        .accessibilityElement(children: .combine)
        .contextMenu {
            if let hash = entry.hash {
                Button("Copy Hash", systemImage: "doc.on.doc") { Clipboard.copy(hash) }
            }
            if let ref = entry.ref {
                Button("Copy Support Code", systemImage: "doc.on.doc") { Clipboard.copy(ref) }
            }
        }
    }
}
