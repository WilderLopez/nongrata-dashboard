// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// The recent checks (last 30 days), with the blocked and since filters.
struct ChecksView: View {
    let session: WorkerSession
    let app: String

    @State private var blockedOnly = false
    @State private var useSince = false
    @State private var since = Calendar.current.startOfDay(for: .now)
    @State private var paginator = Paginator<Check> { _ in Page(app: "", items: [], nextCursor: nil) }

    private struct FilterKey: Hashable {
        var blockedOnly: Bool
        var since: Date?
        var change: Int
    }

    var body: some View {
        List {
            Section {
                Toggle("Blocked only", isOn: $blockedOnly)
                Toggle("Since a date", isOn: $useSince.animation())
                if useSince {
                    DatePicker("Since", selection: $since, in: Date.now.addingTimeInterval(-30 * 86_400)...Date.now)
                }
            }
            Section {
                ForEach(paginator.items) { check in
                    CheckRow(check: check)
                        .onAppear { Task { await paginator.loadMoreIfNeeded(after: check) } }
                }
                PaginationFooter(paginator: paginator)
            } footer: {
                Text("The Worker keeps checks for 30 days. In observation mode, Blocked means it would have been blocked.")
            }
        }
        .overlay {
            if paginator.items.isEmpty && !paginator.isLoading && paginator.lastError == nil {
                ContentUnavailableView("No Checks", systemImage: "checklist", description: Text("Nothing matches these filters."))
            }
        }
        .navigationTitle("Checks")
        .task(id: FilterKey(blockedOnly: blockedOnly, since: useSince ? since : nil, change: session.changeCount)) {
            let client = session.client
            let app = app
            let blocked: Bool? = blockedOnly ? true : nil
            let sinceDate: Date? = useSince ? since : nil
            await paginator.reload { try await client.checks(app: app, blocked: blocked, since: sinceDate, cursor: $0) }
        }
        .refreshable { await paginator.reload() }
    }
}

/// Every ban and unban of one app, newest first, with who acted. Pairings and revocations
/// concern the whole Worker and are in Devices.
struct AdminLogView: View {
    let session: WorkerSession
    let app: String

    @State private var paginator = Paginator<LogEntry> { _ in Page(app: "", items: [], nextCursor: nil) }

    var body: some View {
        List {
            ForEach(paginator.items) { entry in
                LogRow(entry: entry, ownDeviceID: session.ownDeviceID)
                    .onAppear { Task { await paginator.loadMoreIfNeeded(after: entry) } }
            }
            PaginationFooter(paginator: paginator)
        }
        .overlay {
            if paginator.items.isEmpty && !paginator.isLoading && paginator.lastError == nil {
                ContentUnavailableView("No Admin Actions", systemImage: "clock.arrow.circlepath")
            }
        }
        .navigationTitle("Admin Log")
        .task(id: session.changeCount) {
            let client = session.client
            let app = app
            await paginator.reload { try await client.log(app: app, cursor: $0) }
        }
        .refreshable { await paginator.reload() }
    }
}

private struct LogRow: View {
    let entry: LogEntry
    let ownDeviceID: String?

    private var symbol: String {
        switch entry.action {
        case .ban: "nosign"
        case .unban: "arrow.uturn.backward.circle"
        case .pair: "link.badge.plus"
        case .revoke: "iphone.slash"
        case .other: "questionmark.circle"
        }
    }

    private var title: LocalizedStringKey {
        switch entry.action {
        case .ban: "Ban"
        case .unban: "Unban"
        case .pair: "Device paired"
        case .revoke: "Device revoked"
        case .other(let raw): LocalizedStringKey(raw)
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: symbol)
                .foregroundStyle(entry.action == .ban ? .red : .accentColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(title).font(.subheadline.weight(.medium))
                    if let kind = entry.kind { Text(kind.title).font(.caption).foregroundStyle(.secondary) }
                }
                if let ref = entry.ref {
                    LabeledContent("Support code") { CodeText(text: ref) }
                        .font(.caption)
                }
                if let hash = entry.hash {
                    CodeText(text: hash).foregroundStyle(.secondary)
                }
                if let note = entry.note, !note.isEmpty {
                    Text(note).font(.callout)
                }
                if let actor = ActorText.describe(entry, ownDeviceID: ownDeviceID) {
                    Text(actor)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            WhenText(date: entry.createdAt)
        }
        .accessibilityElement(children: .combine)
    }
}
