// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// Everyone banned in the current app, newest first, with infinite scroll. Above them, the
/// devices unbanned by support code that have not opened the app since.
struct BansView: View {
    let session: WorkerSession

    @State private var kind: IdentifierKind?
    @State private var reason: BanReason?
    @State private var search = ""
    @State private var paginator = Paginator<Ban> { _ in Page(app: "", items: [], nextCursor: nil) }
    @State private var pending: [PendingUnban] = []
    @State private var isBanning = false
    @State private var selected: Ban?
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

    /// The Worker has no text search, so the search field filters the loaded pages; the list's
    /// footer keeps asking for more while the matches do not fill the screen.
    private var visible: [Ban] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return paginator.items }
        return paginator.items.filter { $0.hash.hasPrefix(query) || ($0.note?.lowercased().contains(query) ?? false) }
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
                ForEach(visible) { ban in
                    Button { selected = ban } label: { BanRow(ban: ban) }
                        .buttonStyle(.plain)
                        .onAppear { Task { await paginator.loadMoreIfNeeded(after: ban) } }
                        .swipeActions {
                            if session.canModify {
                                Button("Unban") { unbanTarget = UnbanTarget(kind: ban.kind, identifier: .hash(ban.hash)) }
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
        .sheet(item: $selected) { BanDetailSheet(session: session, ban: $0) }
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

private struct BanRow: View {
    let ban: Ban

    private var isAutomatic: Bool { ban.reason == .propagated }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: ban.kind.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(ban.kind.title)
                        .fontWeight(.medium)
                        .foregroundStyle(isAutomatic ? .secondary : .primary)
                    if isAutomatic {
                        Badge(text: "Automatic", color: .purple)
                    }
                }
                if let note = ban.note, !note.isEmpty {
                    Text(note)
                        .font(.subheadline)
                        .lineLimit(2)
                }
                if ban.kind == .install, let ref = SupportCode.ref(installHash: ban.hash) {
                    SupportCodeText(ref: ref, font: .system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                } else {
                    Text(verbatim: "\(ban.hash.prefix(12))…")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer()
            WhenText(date: ban.createdAt)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// One ban in full: what it is, why, since when, and the way out.
private struct BanDetailSheet: View {
    let session: WorkerSession
    let ban: Ban

    @Environment(\.dismiss) private var dismiss
    @State private var isConfirming = false
    @State private var isWorking = false
    @State private var outcome: String?
    @State private var error: String?

    private var target: UnbanTarget { UnbanTarget(kind: ban.kind, identifier: .hash(ban.hash)) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Type") { KindValue(kind: ban.kind) }
                    if ban.kind == .install, let ref = SupportCode.ref(installHash: ban.hash) {
                        LabeledContent("Support code") { SupportCodeText(ref: ref) }
                    }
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
            .formStyle(.grouped)
            // A key of its own: "Ban" alone is the action, and a noun here.
            .navigationTitle(String(localized: "Ban (details title)", defaultValue: "Ban",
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
