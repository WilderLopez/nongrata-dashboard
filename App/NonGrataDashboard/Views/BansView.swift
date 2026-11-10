// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// The banned hashes, newest first, with filters and infinite scroll.
struct BansView: View {
    let session: WorkerSession
    let app: String

    @State private var kind: IdentifierKind?
    @State private var reason: BanReason?
    @State private var search = ""
    @State private var paginator = Paginator<Ban> { _ in Page(app: "", items: [], nextCursor: nil) }
    @State private var isBanning = false
    @State private var unbanTarget: UnbanTarget?

    private struct FilterKey: Hashable {
        var kind: IdentifierKind?
        var reason: BanReason?
        var change: Int
    }

    /// The Worker has no text search, so the search field filters the loaded pages.
    private var visible: [Ban] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return paginator.items }
        return paginator.items.filter { $0.hash.hasPrefix(query) || ($0.note?.lowercased().contains(query) ?? false) }
    }

    var body: some View {
        List {
            ForEach(visible) { ban in
                BanRow(ban: ban)
                    .onAppear { Task { await paginator.loadMoreIfNeeded(after: ban) } }
                    .contextMenu {
                        Button("Copy Hash", systemImage: "doc.on.doc") { Clipboard.copy(ban.hash) }
                        if session.canModify {
                            Button("Unban…", systemImage: "arrow.uturn.backward") {
                                unbanTarget = UnbanTarget(kind: ban.kind, hash: ban.hash)
                            }
                        }
                    }
                    .swipeActions {
                        if session.canModify {
                            Button("Unban") { unbanTarget = UnbanTarget(kind: ban.kind, hash: ban.hash) }
                                .tint(.green)
                        }
                    }
            }
            PaginationFooter(paginator: paginator)
        }
        .overlay {
            if paginator.items.isEmpty && !paginator.isLoading && paginator.lastError == nil {
                ContentUnavailableView("No Bans", systemImage: "nosign",
                                       description: Text("Nothing matches these filters."))
            } else if !search.isEmpty && visible.isEmpty {
                ContentUnavailableView.search(text: search)
            }
        }
        .searchable(text: $search, prompt: Text("Hash prefix or note"))
        .navigationTitle("Bans")
        .toolbar {
            ToolbarItem {
                Menu {
                    Picker("Kind", selection: $kind) {
                        Text("All kinds").tag(IdentifierKind?.none)
                        ForEach(IdentifierKind.allCases) { Text($0.title).tag(Optional($0)) }
                    }
                    Picker("Reason", selection: $reason) {
                        Text("All reasons").tag(BanReason?.none)
                        ForEach(BanReason.allCases) { Text($0.title).tag(Optional($0)) }
                    }
                } label: {
                    Label("Filter", systemImage: kind == nil && reason == nil
                          ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
            }
            if session.canModify {
                ToolbarItem(placement: .primaryAction) {
                    Button("Ban", systemImage: "plus") { isBanning = true }
                }
            }
        }
        .task(id: FilterKey(kind: kind, reason: reason, change: session.changeCount)) {
            let client = session.client
            let app = app, kind = kind, reason = reason
            await paginator.reload { try await client.bans(app: app, kind: kind, reason: reason, cursor: $0) }
        }
        .refreshable { await paginator.reload() }
        .sheet(isPresented: $isBanning) { BanSheet(session: session, app: app) }
        .sheet(item: $unbanTarget) { UnbanSheet(session: session, app: app, target: $0) }
    }
}

private struct BanRow: View {
    let ban: Ban

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(ban.kind.title, systemImage: ban.kind.symbol)
                    .font(.subheadline.weight(.medium))
                Badge(text: ban.reason.title, color: ban.reason == .manual ? .red : .purple)
                Spacer()
                WhenText(date: ban.createdAt)
            }
            CodeText(text: ban.hash)
                .foregroundStyle(.secondary)
            if let note = ban.note, !note.isEmpty {
                Text(note)
                    .font(.callout)
                    .lineLimit(3)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
