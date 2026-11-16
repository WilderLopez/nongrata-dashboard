// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// Everyone banned in the current app, newest first, with infinite scroll: one row per device,
/// whatever the number of identifiers it is banned by, and one per ban the Worker cannot tie to
/// a device. Above them, the devices unbanned by support code that have not opened the app since.
struct BansView: View {
    let session: WorkerSession

    @State private var kind: IdentifierKind?
    @State private var reason: BanReason?
    @State private var search = ""
    @State private var paginator = Paginator<Ban> { _ in Page(app: "", items: [], nextCursor: nil) }
    @State private var pending: [PendingUnban] = []
    @State private var isBanning = false
    @State private var selected: BanGroup?
    @State private var unbanTarget: UnbanTarget?
    @State private var unbanError: String?

    private var app: String? { session.currentApp?.name }

    private struct FilterKey: Hashable {
        var app: String?
        var kind: IdentifierKind?
        var reason: BanReason?
        var change: Int
    }

    private var isFiltering: Bool { kind != nil || reason != nil }

    /// The bans of one device may come in different pages: the rows are regrouped as they load.
    /// The Worker has no text search, so the search field filters the loaded pages; the list's
    /// footer keeps asking for more while the matches do not fill the screen.
    private var visible: [BanGroup] {
        let groups = paginator.items.groupedByDevice()
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return groups }
        return groups.filter { group in
            (group.ref?.lowercased().hasPrefix(query) ?? false)
                || group.bans.contains { $0.hash.hasPrefix(query) || ($0.note?.lowercased().contains(query) ?? false) }
        }
    }

    var body: some View {
        List {
            if !pending.isEmpty && !isFiltering && search.isEmpty {
                Section {
                    ForEach(pending) { unban in
                        NavigationLink(value: Destination.device(ref: unban.ref)) {
                            LabeledContent {
                                WhenText(date: unban.scheduledAt)
                            } label: {
                                Label { SupportCodeText(ref: unban.ref) } icon: { Image(systemName: "clock.badge.checkmark") }
                            }
                        }
                    }
                } header: {
                    Text("Unbanned, waiting for their next check")
                } footer: {
                    Text("Each gets back in the next time it opens the app.")
                }
            }
            Section {
                ForEach(visible) { group in
                    Button { selected = group } label: {
                        // Unbanned by support code alone, its manual ban stays until its next check.
                        BanRow(group: group, isUnbanPending: pending.contains { $0.ref == group.ref })
                    }
                    .buttonStyle(.plain)
                    .onAppear { Task { await paginator.loadMoreIfNeeded(after: group.bans[group.bans.count - 1]) } }
                    .swipeActions {
                        if session.canModify {
                            Button("Unban") { unbanTarget = .row(group) }
                                .tint(.green)
                        }
                    }
                }
                PaginationFooter(paginator: paginator)
            }
        }
        .overlay {
            if paginator.isKnownEmpty {
                if isFiltering {
                    ContentUnavailableView("No Matches", systemImage: "line.3.horizontal.decrease.circle",
                                           description: Text("Nothing matches these filters."))
                } else if pending.isEmpty {
                    ContentUnavailableView("Nobody Is Banned", systemImage: "checkmark.shield")
                }
            } else if !search.isEmpty && visible.isEmpty && !paginator.hasMore && paginator.lastError == nil {
                ContentUnavailableView.search(text: search)
            }
        }
        .searchable(text: $search, prompt: Text("Note, support code or hash"))
        .navigationTitle(session.hasSeveralApps && session.currentApp != nil
                         ? String(localized: "Banned · \(session.currentApp!.name)") : String(localized: "Banned"))
        .appSwitcher(session)
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Menu {
                    Picker("Type", selection: $kind) {
                        Text("Any type").tag(IdentifierKind?.none)
                        ForEach(IdentifierKind.allCases) { Label($0.title, systemImage: $0.symbol).tag(Optional($0)) }
                    }
                    Picker("Origin", selection: $reason) {
                        Text("Any origin").tag(BanReason?.none)
                        ForEach(BanReason.allCases) { Text($0.title).tag(Optional($0)) }
                    }
                } label: {
                    Label("Filter", systemImage: isFiltering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
            }
            if session.canModify {
                ToolbarItem(placement: .primaryAction) {
                    Button("Ban", systemImage: "plus") { isBanning = true }
                }
            }
        }
        .task(id: FilterKey(app: app, kind: kind, reason: reason, change: session.changeCount)) {
            guard let app else { return }
            let client = session.client
            let kind = kind, reason = reason
            // Coming back from a device or a sheet keeps the pages and the place in the list.
            await paginator.load(FilterKey(app: app, kind: kind, reason: reason, change: session.changeCount)) {
                try await client.bans(app: app, kind: kind, reason: reason, cursor: $0)
            }
        }
        .task(id: FilterKey(app: app, change: session.changeCount)) { await loadPending() }
        .refreshable {
            await paginator.reload()
            await loadPending()
        }
        .sheet(isPresented: $isBanning) { BanSheet(session: session) }
        .sheet(item: $selected) { BanDetailSheet(session: session, group: $0) }
        .confirmationDialog(Unbanning.title(unbanTarget, app: app),
                            isPresented: Binding(get: { unbanTarget != nil }, set: { if !$0 { unbanTarget = nil } }),
                            titleVisibility: .visible, presenting: unbanTarget) { target in
            Button("Unban") {
                Task {
                    do {
                        _ = try await Unbanning.run(target, in: session)
                    } catch is CancellationError {
                    } catch {
                        unbanError = ErrorText.message(for: error)
                    }
                }
            }
        } message: { target in
            Unbanning.message(target, app: app)
        }
        .alert("Could Not Unban", isPresented: Binding(get: { unbanError != nil }, set: { if !$0 { unbanError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(unbanError ?? "")
        }
    }

    /// A hint, not the list: when it fails the section just stays away.
    private func loadPending() async {
        guard let app else { return }
        do {
            pending = try await session.client.pendingUnbans(app: app)
        } catch is CancellationError {
        } catch {
            pending = []
        }
    }
}

/// A device by its support code and the kinds it is banned by, or a lone ban by its kind.
private struct BanRow: View {
    let group: BanGroup
    var isUnbanPending = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: group.isDevice ? "iphone" : group.newest.kind.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    if let ref = group.ref {
                        SupportCodeText(ref: ref)
                            .foregroundStyle(group.isAutomatic ? .secondary : .primary)
                    } else {
                        Text(group.newest.kind.title)
                            .fontWeight(.medium)
                            .foregroundStyle(group.isAutomatic ? .secondary : .primary)
                    }
                    if isUnbanPending {
                        Badge(text: "Unban pending", color: .orange)
                    } else if group.isAutomatic {
                        Badge(text: "Automatic", color: .purple)
                    }
                }
                if let note = group.note {
                    Text(note)
                        .font(.subheadline)
                        .lineLimit(2)
                }
                if group.isDevice {
                    kinds
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(verbatim: "\(group.newest.hash.prefix(12))…")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer()
            WhenText(date: group.newest.createdAt)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// "Device (idfv), Install, iCloud account", as one text so it wraps like a sentence.
    private var kinds: Text {
        group.kinds.dropFirst().reduce(Text(group.kinds[0].title)) { $0 + Text(verbatim: ", ") + Text($1.title) }
    }
}

/// One row in full: the device and each of its bans (what it is, why, since when), and the way
/// out.
private struct BanDetailSheet: View {
    let session: WorkerSession
    let group: BanGroup

    @Environment(\.dismiss) private var dismiss
    @State private var isConfirming = false
    @State private var isWorking = false
    @State private var outcome: String?
    @State private var error: String?

    private var target: UnbanTarget { .row(group) }

    var body: some View {
        NavigationStack {
            Form {
                // A device has a ban per identifier below: its one action stays on top.
                if let ref = group.ref {
                    Section {
                        LabeledContent("Support code") { SupportCodeText(ref: ref).textSelection(.enabled) }
                    }
                    unbanSection
                }
                ForEach(group.bans) { ban in
                    Section {
                        LabeledContent("Type") { KindValue(kind: ban.kind) }
                        LabeledContent("Origin") { Text(ban.reason.title) }
                        LabeledContent("Since") { Text(ban.createdAt, format: .dateTime.day().month().year().hour().minute()) }
                        if let note = ban.note, !note.isEmpty {
                            LabeledContent("Note", value: note)
                        }
                        DisclosureGroup("Hash") {
                            CodeText(text: ban.hash)
                            Button("Copy Hash", systemImage: "doc.on.doc") { Clipboard.copy(ban.hash) }
                        }
                    } footer: {
                        Text(ban.reason.explanation)
                    }
                }
                if !group.isDevice { unbanSection }
            }
            .formStyle(.grouped)
            // A key of its own: "Ban" alone is the action, and a noun here.
            .navigationTitle(group.isDevice ? String(localized: "Device")
                             : String(localized: "Ban (details title)", defaultValue: "Ban",
                                      comment: "Title of one ban's details: the noun, not the action"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog(Unbanning.title(target, app: session.currentApp?.name), isPresented: $isConfirming,
                                titleVisibility: .visible) {
                Button("Unban") { Task { await unban() } }
            } message: {
                Unbanning.message(target, app: session.currentApp?.name)
            }
            .interactiveDismissDisabled(isWorking)
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 380)
        #endif
    }

    @ViewBuilder
    private var unbanSection: some View {
        if session.canModify {
            Section {
                if let outcome {
                    Label(outcome, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else if isWorking {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Button("Unban…", systemImage: "lock.open") { isConfirming = true }
                }
                if let error { ErrorBanner(message: error) }
            }
        }
    }

    private func unban() async {
        isWorking = true
        defer { isWorking = false }
        do {
            outcome = try await Unbanning.run(target, in: session)
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = ErrorText.message(for: error)
        }
    }
}
