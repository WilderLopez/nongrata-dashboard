// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// Everyone banned in the current app, newest first, with infinite scroll: one row per device,
/// whatever the number of identifiers it is banned by, and one per ban the Worker cannot tie to
/// a device. Above them, the devices unbanned by support code that have not opened the app since.
/// A device banned that has not been blocked yet says so: a ban waits for the device's next check.
struct BansView: View {
    let session: WorkerSession

    @Environment(AppModel.self) private var model
    @State private var kind: IdentifierKind?
    @State private var reason: BanReason?
    @State private var search = ""
    @State private var paginator = Paginator<Ban> { _ in Page(app: "", items: [], nextCursor: nil) }
    @State private var pending: [PendingUnban] = []
    /// By row, for the rows whose bans alone do not tell whether the device was blocked since.
    @State private var deliveries: [String: BanDelivery] = [:]
    @State private var isBanning = false
    @State private var selected: BanGroup?
    @State private var unbanTarget: UnbanTarget?
    @State private var unbanError: String?
    /// Where the details sheet asked to go, once it has closed.
    @State private var afterDetails: Destination?

    private var app: String? { session.currentApp?.name }

    private struct FilterKey: Hashable {
        var app: String?
        var kind: IdentifierKind?
        var reason: BanReason?
        var change: Int
    }

    private var isFiltering: Bool { kind != nil || reason != nil }

    /// The rows only the device's checks can tell about, and since when: asked again when a page
    /// or a change brings another.
    private struct DeliveryKey: Hashable {
        var app: String?
        var change: Int
        var open: [String: Date]
    }

    private var deliveryKey: DeliveryKey {
        let open = paginator.items.groupedByDevice().filter { $0.settledDelivery == nil }
        return DeliveryKey(app: app, change: session.changeCount,
                           open: Dictionary(open.map { ($0.id, $0.bannedSince) }, uniquingKeysWith: { first, _ in first }))
    }

    private func delivery(of group: BanGroup) -> BanDelivery? {
        group.settledDelivery ?? deliveries[group.id]
    }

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
                            .opensDetail()
                        }
                        .contextMenu {
                            Button("Copy Support Code", systemImage: "doc.on.doc") { Clipboard.copy(unban.ref) }
                        }
                    }
                } header: {
                    Text("Unban pending")
                } footer: {
                    Text("Each of these devices gets back in the next time it opens the app.").listFooter()
                }
            }
            Section {
                ForEach(visible) { group in
                    Button { selected = group } label: {
                        // Unbanned by support code alone, its manual ban stays until its next check.
                        BanRow(group: group, isUnbanPending: pending.contains { $0.ref == group.ref },
                               delivery: delivery(of: group), isObserving: session.currentApp?.enforce == false)
                    }
                    .buttonStyle(.plain)
                    .onAppear { Task { await paginator.loadMoreIfNeeded(after: group.bans[group.bans.count - 1]) } }
                    .swipeActions {
                        if session.canModify {
                            Button("Unban") { unbanTarget = .row(group) }
                                .tint(.green)
                        }
                    }
                    // A swipe needs a trackpad on the Mac: the same and more on a right click.
                    .contextMenu {
                        if session.canModify {
                            Button("Unban…", systemImage: "lock.open") { unbanTarget = .row(group) }
                        }
                        if let ref = group.ref {
                            Button("Copy Support Code", systemImage: "doc.on.doc") { Clipboard.copy(ref) }
                        } else {
                            Button("Copy Hash", systemImage: "doc.on.doc") { Clipboard.copy(group.newest.hash) }
                        }
                    }
                }
                // Without an app there is nothing to ask for: the overlay says why.
                if app != nil { PaginationFooter(paginator: paginator) }
            } header: {
                // A forgotten filter would make a banned device look unbanned.
                if isFiltering {
                    HStack {
                        Text("Filtered list")
                        Spacer()
                        Button("Show All") {
                            kind = nil
                            reason = nil
                        }
                        .font(.footnote)
                    }
                    .textCase(nil)
                }
            }
        }
        .overlay {
            if app == nil {
                AppsUnavailableView(session: session)
            } else if paginator.isKnownEmpty {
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
        .searchable(text: $search, prompt: Text("Code, note or hash"))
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
                .accessibilityValue(isFiltering ? Text("On") : Text("Off"))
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
        .task(id: deliveryKey) { await loadDeliveries() }
        .refreshes {
            guard app != nil else {
                await session.loadApps(force: true)
                return
            }
            await paginator.reload()
            await loadPending()
            await loadDeliveries()
        }
        .sheet(isPresented: $isBanning) { BanSheet(session: session) }
        .sheet(item: $selected, onDismiss: showAfterDetails) { group in
            BanDetailSheet(session: session, group: group, delivery: delivery(of: group)) { afterDetails = $0 }
        }
        .confirmationDialog(Unbanning.title(unbanTarget, app: app),
                            isPresented: Binding(get: { unbanTarget != nil }, set: { if !$0 { unbanTarget = nil } }),
                            titleVisibility: .visible, presenting: unbanTarget) { target in
            Button("Unban") {
                Task {
                    do {
                        _ = try await Unbanning.run(target, in: session)
                    } catch is CancellationError {
                    } catch SigningKeyError.authenticationFailed {
                        // Face ID or Touch ID was cancelled: nothing was sent, nothing to report.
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

    /// Pushed once the sheet is gone: pushing under a sheet that is closing can be dropped.
    private func showAfterDetails() {
        guard let destination = afterDetails else { return }
        afterDetails = nil
        model.path.append(destination)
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

    /// A hint too: when it fails the rows say nothing about it.
    private func loadDeliveries() async {
        guard let app else { return }
        let groups = paginator.items.groupedByDevice()
        guard groups.contains(where: { $0.settledDelivery == nil }) else {
            deliveries = [:]
            return
        }
        do {
            deliveries = try await session.client.banDeliveries(app: app, groups: groups)
        } catch is CancellationError {
        } catch {
            deliveries = [:]
        }
    }
}

/// A device by its support code and the kinds it is banned by, or a lone ban by its kind.
private struct BanRow: View {
    let group: BanGroup
    var isUnbanPending = false
    var delivery: BanDelivery?
    /// Blocking is off: a banned device is recorded, not kept out.
    var isObserving = false

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the accessibility text sizes the badge goes under the title and the note is whole.
        let titleLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        DatedRow(date: group.newest.createdAt) {
            Image(systemName: group.isDevice ? "iphone" : group.newest.kind.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 24)
                .accessibilityHidden(true)
        } content: {
            titleLayout {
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
                } else if delivery == .pending {
                    // The ban is made; the device learns of it on its next check.
                    Badge(text: isObserving ? "Not seen yet" : "Ban pending", color: .orange)
                } else if group.isAutomatic {
                    Badge(text: "Automatic", color: .purple)
                }
            }
            if let note = group.note {
                Text(note)
                    .font(.subheadline)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            }
            if group.isDevice {
                kinds
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                // Only tells two rows of the same type apart by eye: read aloud it is noise.
                Text(verbatim: "\(group.newest.hash.prefix(12))…")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        // It opens its details, like the rows of Home and Activity: say so the same way.
        .withChevron()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// "Vendor ID (IDFV), Install ID, iCloud account", as one text so it wraps like a sentence.
    private var kinds: Text {
        group.kinds.dropFirst().reduce(Text(group.kinds[0].title)) { $0 + Text(verbatim: ", ") + Text($1.title) }
    }
}

/// One row in full: what the row is, why and since when, the way out, and each of its bans
/// (what it is, why, since when), the ones an administrator added first.
private struct BanDetailSheet: View {
    let session: WorkerSession
    let group: BanGroup
    var delivery: BanDelivery?
    /// Goes to a screen once the sheet has closed.
    let show: (Destination) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isConfirming = false
    @State private var isWorking = false
    @State private var outcome: String?
    @State private var error: String?

    private var target: UnbanTarget { .row(group) }
    private var isObserving: Bool { session.currentApp?.enforce == false }

    /// Whether the ban reached the device, in a word and in a sentence. Nothing when the checks
    /// the Worker keeps cannot tell.
    private var status: (title: LocalizedStringKey, detail: String)? {
        switch delivery {
        case .applied(let at):
            let when = at.formatted(.dateTime.day().month().year().hour().minute())
            return isObserving
                ? ("Would have been blocked", String(localized: "Blocking is off: this device was recorded as blocked on \(when), but it got in."))
                : ("Applied", String(localized: "This device was blocked on \(when)."))
        case .pending:
            return isObserving
                ? ("Not seen yet", String(localized: "This device has not checked in since the ban. Blocking is off, so it will only be recorded as blocked."))
                : ("Pending", String(localized: "This device has not checked in since the ban. It is blocked the next time it opens the app; an app left open can take a few hours to check again."))
        case .unknown, .noDevice, nil:
            return nil
        }
    }

    /// The note and the dates that explain a ban come from an administrator: the Worker's
    /// automatic bans repeat the same footer.
    private var bans: [Ban] {
        group.bans.filter { $0.reason == .manual } + group.bans.filter { $0.reason != .manual }
    }

    var body: some View {
        NavigationStack {
            Form {
                // A device has a ban per identifier below: what support needs, and its one
                // action, stay on top.
                if let ref = group.ref {
                    Section {
                        LabeledContent("Support code") { SupportCodeText(ref: ref).textSelection(.enabled) }
                        if let note = group.note {
                            LabeledContent("Note", value: note)
                        }
                        LabeledContent("Since") { Text(group.bannedSince, format: .dateTime.day().month().year().hour().minute()) }
                        if let status {
                            LabeledContent("Status") { Text(status.title) }
                        }
                        Button {
                            dismiss()
                            show(.device(ref: ref, installHash: group.bans.first { $0.kind == .install }?.hash))
                        } label: {
                            Label("Recent checks", systemImage: "clock.arrow.circlepath")
                                .withChevron()
                                .contentShape(Rectangle())
                        }
                        .tint(.primary)
                        #if os(macOS)
                        // A row, not a push button.
                        .buttonStyle(.plain)
                        #endif
                    } footer: {
                        if let status { Text(status.detail) }
                    }
                    unbanSection
                }
                ForEach(bans) { ban in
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
                        if delivery == .noDevice, !isObserving {
                            // No device to wait for: the ones it blocks show up on their own.
                            Text("Added by an administrator. It blocks any device that carries this identifier, on its next check; each one then gets a row of its own, marked Automatic.")
                        } else {
                            Text(ban.reason.explanation)
                        }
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
                    StatusLabel(title: Text(outcome), systemImage: "checkmark.circle.fill", color: .green)
                } else if isWorking {
                    ProgressView().frame(maxWidth: .infinity)
                } else if group.isDevice {
                    // The same button as on the device's screen.
                    ProminentRowButton(action: { isConfirming = true }) {
                        Label("Unban This Device…", systemImage: "lock.open")
                    }
                } else {
                    Button("Unban…", systemImage: "lock.open") { isConfirming = true }
                }
                if let error { ErrorBanner(message: error) }
            }
        } else {
            Section {} footer: { ReadOnlyNote() }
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

private extension View {
    /// The chevron of a row that opens something, for a row that is a button: a list draws one
    /// only for a navigation link, and on the Mac not even there.
    func withChevron() -> some View {
        HStack {
            // Not a spacer: one would take half the width a row's own spacer leaves.
            frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                #if os(macOS)
                .font(.caption.weight(.semibold))
                #else
                .font(.footnote.weight(.semibold))
                #endif
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
    }
}
