// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// Everyone banned in the current app, newest first, with infinite scroll.
struct BansView: View {
    let session: WorkerSession

    @State private var kind: IdentifierKind?
    @State private var reason: BanReason?
    @State private var search = ""
    @State private var paginator = Paginator<Ban> { _ in Page(app: "", items: [], nextCursor: nil) }
    @State private var isBanning = false
    @State private var selected: Ban?

    private var app: String? { session.currentApp?.name }

    private struct FilterKey: Hashable {
        var app: String?
        var kind: IdentifierKind?
        var reason: BanReason?
        var change: Int
    }

    private var isFiltering: Bool { kind != nil || reason != nil }

    /// The Worker has no text search, so the search field filters the loaded pages.
    private var visible: [Ban] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return paginator.items }
        return paginator.items.filter { $0.hash.hasPrefix(query) || ($0.note?.lowercased().contains(query) ?? false) }
    }

    var body: some View {
        List {
            Section {
                ForEach(visible) { ban in
                    Button { selected = ban } label: { BanRow(ban: ban) }
                        .buttonStyle(.plain)
                        .onAppear { Task { await paginator.loadMoreIfNeeded(after: ban) } }
                        .swipeActions {
                            if session.canModify {
                                Button("Unban") { selected = ban }
                                    .tint(.green)
                            }
                        }
                }
                PaginationFooter(paginator: paginator)
            } footer: {
                if !paginator.items.isEmpty {
                    Text("Automatic bans were added by the Worker when a blocked device carried that identifier. Tap a ban for details.")
                }
            }
        }
        .overlay {
            if paginator.items.isEmpty && !paginator.isLoading && paginator.lastError == nil {
                if isFiltering {
                    ContentUnavailableView("No Matches", systemImage: "line.3.horizontal.decrease.circle",
                                           description: Text("Nothing matches these filters."))
                } else {
                    ContentUnavailableView {
                        Label("Nobody Is Banned", systemImage: "checkmark.shield")
                    } description: {
                        Text("Bans you add here, and the ones the Worker spreads automatically, appear in this list.")
                    } actions: {
                        if session.canModify {
                            Button("Ban an Identifier…") { isBanning = true }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                }
            } else if !search.isEmpty && visible.isEmpty {
                ContentUnavailableView.search(text: search)
            }
        }
        .searchable(text: $search, prompt: Text("Note or start of a hash"))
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
            await paginator.reload { try await client.bans(app: app, kind: kind, reason: reason, cursor: $0) }
        }
        .refreshable { await paginator.reload() }
        .sheet(isPresented: $isBanning) { BanSheet(session: session) }
        .sheet(item: $selected) { BanDetailSheet(session: session, ban: $0) }
    }
}

private struct BanRow: View {
    let ban: Ban

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: ban.kind.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(ban.kind.title).fontWeight(.medium)
                    if ban.reason == .propagated {
                        Badge(text: "Automatic", color: .purple)
                    }
                }
                if let note = ban.note, !note.isEmpty {
                    Text(note)
                        .font(.subheadline)
                        .lineLimit(2)
                }
                Text(verbatim: "\(ban.hash.prefix(12))…")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            WhenText(date: ban.createdAt)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// One ban in full: what it is, why, since when, and the way out.
private struct BanDetailSheet: View {
    let session: WorkerSession
    let ban: Ban

    @Environment(\.dismiss) private var dismiss
    @State private var unbanTarget: UnbanTarget?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Type") { Label(ban.kind.title, systemImage: ban.kind.symbol) }
                    if ban.kind == .install, let ref = SupportCode.ref(installHash: ban.hash) {
                        LabeledContent("Support code") { SupportCodeText(ref: ref, font: .system(.body, design: .monospaced)) }
                    }
                    LabeledContent("Origin") { Text(ban.reason.title) }
                    LabeledContent("Since") { Text(ban.createdAt, format: .dateTime.day().month().year().hour().minute()) }
                    if let note = ban.note, !note.isEmpty {
                        LabeledContent("Note", value: note)
                    }
                } footer: {
                    Text(ban.reason.explanation)
                }
                Section {
                    CodeText(text: ban.hash)
                    Button("Copy Hash", systemImage: "doc.on.doc") { Clipboard.copy(ban.hash) }
                } header: {
                    Text("Hash")
                } footer: {
                    Text("Only this fingerprint is stored, never the identifier itself.")
                }
                if session.canModify {
                    Section {
                        Button("Unban…", systemImage: "lock.open") {
                            unbanTarget = UnbanTarget(kind: ban.kind, identifier: .hash(ban.hash))
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Ban")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $unbanTarget, onDismiss: { dismiss() }) { UnbanSheet(session: session, target: $0) }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 380)
        #endif
    }
}
