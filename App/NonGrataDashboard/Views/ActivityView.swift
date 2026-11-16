// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// What happened lately in the current app: the devices that were blocked, every check, and the
/// bans and unbans administrators made.
struct ActivityView: View {
    let session: WorkerSession

    private enum Mode: Hashable, CaseIterable {
        case blocked, checks, changes

        /// Each tab names what it lists. "Blocked" is also one check's state, which Spanish says
        /// in the singular: here it is the plural.
        var title: String {
            switch self {
            case .blocked: String(localized: "Blocked (activity tab)", defaultValue: "Blocked",
                                  comment: "Activity tab: the devices that were blocked, plural")
            case .checks: String(localized: "All checks")
            case .changes: String(localized: "Changes")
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
                switch mode {
                case .blocked:
                    let devices = checks.items.groupedByDevice()
                    ForEach(devices) { device in
                        Group {
                            if let ref = device.latest.ref {
                                NavigationLink(value: Destination.device(ref: ref)) { BlockedDeviceRow(device: device).opensDetail() }
                                    .contextMenu { copySupportCode(ref) }
                            } else {
                                BlockedDeviceRow(device: device)
                            }
                        }
                        .onAppear {
                            guard device.id == devices.last?.id, let last = checks.items.last else { return }
                            Task { await checks.loadMoreIfNeeded(after: last) }
                        }
                    }
                    if app != nil { PaginationFooter(paginator: checks) }
                case .checks:
                    ForEach(checks.items) { check in
                        if let ref = check.ref {
                            NavigationLink(value: Destination.device(ref: ref)) { CheckRow(check: check).opensDetail() }
                                .contextMenu { copySupportCode(ref) }
                                .onAppear { Task { await checks.loadMoreIfNeeded(after: check) } }
                        } else {
                            CheckRow(check: check)
                        }
                    }
                    if app != nil { PaginationFooter(paginator: checks) }
                case .changes:
                    ForEach(changes.items) { entry in
                        ChangeRow(entry: entry, ownDeviceID: session.ownDeviceID)
                            .onAppear { Task { await changes.loadMoreIfNeeded(after: entry) } }
                    }
                    if app != nil { PaginationFooter(paginator: changes) }
                }
            } header: {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Show", selection: $mode) {
                        ForEach(Mode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    note
                        .font(.footnote)
                        .fontWeight(.regular)
                        .foregroundStyle(.secondary)
                }
                .textCase(nil)
                .padding(.bottom, 8)
            }
        }
        .overlay { emptyState }
        .navigationTitle(session.hasSeveralApps && session.currentApp != nil
                         ? String(localized: "Activity · \(session.currentApp!.name)") : String(localized: "Activity"))
        .appSwitcher(session)
        .task(id: LoadKey(app: app, mode: mode, change: session.changeCount)) {
            guard let app else { return }
            let client = session.client
            // Coming back from a device keeps the pages and the place in the list.
            let key = LoadKey(app: app, mode: mode, change: session.changeCount)
            switch mode {
            case .blocked: await checks.load(key) { try await client.checks(app: app, blocked: true, cursor: $0) }
            case .checks: await checks.load(key) { try await client.checks(app: app, cursor: $0) }
            case .changes: await changes.load(key) { try await client.log(app: app, cursor: $0) }
            }
        }
        .refreshes {
            guard app != nil else {
                await session.loadApps(force: true)
                return
            }
            switch mode {
            case .blocked, .checks: await checks.reload()
            case .changes: await changes.reload()
            }
        }
    }

    /// A line under the tabs, where it is read before the list: a footer would come after an
    /// endless list.
    @ViewBuilder
    private var note: some View {
        switch mode {
        case .blocked where session.currentApp?.enforce == false:
            Text("Blocking is off, so these devices were let in.")
        case .checks:
            Text("A check is each time the app asks whether a device may come in: when it opens, comes back, signs in or signs up.")
        default:
            EmptyView()
        }
    }

    private func copySupportCode(_ ref: String) -> some View {
        Button("Copy Support Code", systemImage: "doc.on.doc") { Clipboard.copy(ref) }
    }

    @ViewBuilder
    private var emptyState: some View {
        switch mode {
        // Without an app nothing was asked: say why instead of waiting or calling it empty.
        case _ where app == nil:
            AppsUnavailableView(session: session)
        case .blocked where checks.isKnownEmpty:
            ContentUnavailableView("Nothing Blocked", systemImage: "checkmark.circle",
                                   description: Text("No device was blocked in the last 30 days."))
        case .checks where checks.isKnownEmpty:
            ContentUnavailableView("No Checks Yet", systemImage: "clock",
                                   description: Text("No device has opened the app in the last 30 days."))
        case .changes where changes.isKnownEmpty:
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
            return Text(String(localized: "Banned (change)", defaultValue: "Banned", comment: "Title of a ban in the list of changes"))
        case .unban:
            if entry.ref != nil { return Text("Unbanned a device") }
            if let kind = entry.kind { return Text("Unbanned \(Text(kind.title).foregroundStyle(.secondary))") }
            return Text(String(localized: "Unbanned (change)", defaultValue: "Unbanned", comment: "Title of an unban in the list of changes"))
        case .pair: return Text("Device paired")
        case .revoke: return Text("Device revoked")
        case .other(let raw): return Text(verbatim: raw)
        }
    }

    var body: some View {
        DatedRow(date: entry.createdAt) {
            Image(systemName: symbol)
                .foregroundStyle(entry.action == .ban ? .red : .green)
                .accessibilityHidden(true)
        } content: {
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
                    // For the eye only: the whole hash is in the row's menu, Copy Hash.
                    Text(verbatim: "\(hash.prefix(12))…")
                        .font(.system(.caption, design: .monospaced))
                        .accessibilityHidden(true)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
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
