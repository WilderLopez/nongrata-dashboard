// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// One device, found by the support code its suspended screen shows (or by its install ID): is
/// it blocked, and the one button that changes that.
struct DeviceView: View {
    let session: WorkerSession
    let ref: String
    /// The hash of its install ID, when it was found by it: then it can be banned too.
    var installHash: String?

    @State private var result: RefLookup?
    /// The install ID's row in the ban list, when `installHash` is known and it is banned.
    @State private var installBan: Ban?
    @State private var error: String?
    @State private var isLoading = false
    @State private var isConfirmingUnban = false
    @State private var isWorking = false
    @State private var actionError: String?
    @State private var banTarget: BanTarget?
    /// The device's checks beyond the lookup's few, a page at a time; `nil` until asked for.
    @State private var history: Paginator<Check>?

    /// How many checks a lookup brings at most: with that many, there may be earlier ones.
    private static let lookupChecks = 20

    private var app: String? { session.currentApp?.name }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    SupportCodeText(ref: ref, font: .system(.largeTitle, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                    if let result {
                        let status = status(of: result)
                        // Red reads well at this size and says "kept out"; green and orange do
                        // not, so there the colour is the icon's alone.
                        StatusLabel(title: status.title.foregroundStyle(status.color == .red ? Color.red : Color.primary),
                                    systemImage: status.symbol, color: status.color)
                            .font(.headline)
                        Text(status.detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        if status.isBlocked, let last = result.checks.first, let why = CheckRow.reason(last) {
                            why.font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                        if status.isBlocked, !status.isUnknown, session.currentApp?.enforce == false {
                            StatusLabel(title: Text("Blocking is off: it is recorded as blocked, but it still gets in."),
                                        systemImage: "eye.fill", color: .orange)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    } else if isLoading {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                // On the Mac a separator would start under the centred text, at mid width.
                .listRowSeparator(.hidden)
            } footer: {
                if let result {
                    if !session.canModify {
                        if action(for: result) != nil { ReadOnlyNote() }
                    } else if action(for: result) == nil {
                        // The Worker keeps no identifier of a device it lets in, and the 8
                        // characters of a support code are not the hash a ban needs.
                        Text("To ban it, find it by its install ID: your app can send it to your backend or logs. A support code alone cannot ban a device.")
                    }
                }
            }
            if let error {
                Section { ErrorBanner(message: error) { Task { await load() } } }
            }
            if let result {
                if session.canModify, let action = action(for: result) { actionSection(action) }
                if let users = result.users, !users.isEmpty { accountsSection(users, more: result.usersMore == true) }
                checksSection(result)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Device")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: "\(app ?? "")#\(session.changeCount)") { await load() }
        .refreshes { await load() }
        .confirmationDialog("Unban device \(ref)?", isPresented: $isConfirmingUnban, titleVisibility: .visible) {
            Button("Unban") { Task { await unban() } }
        } message: {
            if isUnknown {
                Text("If the code is wrong, nobody is unbanned. If it is right, the device gets back in the next time it opens the app.")
            } else {
                Text("It gets back in the next time it opens the app.")
            }
        }
        .sheet(item: $banTarget) { BanSheet(session: session, target: $0) }
    }

    // MARK: Sections

    private enum Action { case ban, unban }

    /// Unban whatever keeps it out; ban it when it is in (or about to be let in) and its install
    /// ID is known. Banning over a pending unban cancels it: the Ban sheet asks twice.
    private func action(for result: RefLookup) -> Action? {
        let status = status(of: result)
        if status.isBlocked, !status.isPendingUnban { return .unban }
        return installHash == nil ? nil : .ban
    }

    private var isUnknown: Bool {
        result.map { status(of: $0).isUnknown } ?? false
    }

    @ViewBuilder
    private func actionSection(_ action: Action) -> some View {
        Section {
            if isWorking {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                switch action {
                case .unban where isUnknown:
                    // Probably a mistyped code: not the screen's main action.
                    Button("Unban Anyway…", systemImage: "lock.open") { isConfirmingUnban = true }
                case .unban:
                    ProminentRowButton(action: { isConfirmingUnban = true }) {
                        Label("Unban This Device…", systemImage: "lock.open")
                    }
                case .ban:
                    Button("Ban This Device…", systemImage: "nosign", role: .destructive) {
                        if let installHash { banTarget = BanTarget(kind: .install, identifier: .hash(installHash)) }
                    }
                }
            }
            if let actionError {
                ErrorBanner(message: actionError)
            }
        }
    }

    /// The accounts used on this device, each a door to its screen: ban it there, or see where
    /// else it was used.
    private func accountsSection(_ users: [LinkedUser], more: Bool) -> some View {
        Section {
            ForEach(users) { user in
                NavigationLink(value: Destination.account(hash: user.hash)) { LinkedUserRow(user: user) }
                    .contextMenu {
                        Button("Copy Hash", systemImage: "doc.on.doc") { Clipboard.copy(user.hash) }
                    }
            }
        } header: {
            Text("Accounts")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("The accounts used on this device. The Worker keeps only their hashes, so it cannot say whose they are. Open one to ban it or to see its other devices.")
                if more { Text("Only the 100 used most recently are listed.") }
            }
        }
    }

    /// The lookup's checks, or the pages read since "Show Earlier Checks". Not an endless list:
    /// a form on the Mac shows every row at once, and would ask for every page.
    private func checksSection(_ result: RefLookup) -> some View {
        let checks = history.flatMap { $0.items.isEmpty ? nil : $0.items } ?? result.checks
        return Section {
            if checks.isEmpty {
                Text("None in the last 30 days.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(checks) { CheckRow(check: $0, showsRef: false) }
            }
            if let history {
                if let error = history.lastError {
                    ErrorBanner(message: ErrorText.message(for: error)) { Task { await history.loadNext() } }
                } else if history.isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Loading more")
                } else if history.hasMore {
                    Button("Show Earlier Checks") { Task { await history.loadNext() } }
                }
            } else if result.checks.count >= Self.lookupChecks {
                Button("Show Earlier Checks") { Task { await showHistory() } }
            }
        } header: {
            Text("Recent checks")
        } footer: {
            if let history, !history.hasMore, history.lastError == nil {
                Text("These are all its checks of the last 30 days.")
            }
        }
    }

    // MARK: Status

    private struct Status {
        var title: Text
        var symbol: String
        var color: Color
        var detail: LocalizedStringKey
        /// Something keeps it out (or would, in observation mode): Unban is the action.
        var isBlocked = false
        var isPendingUnban = false
        /// Nothing with this support code was seen: most likely it was mistyped.
        var isUnknown = false
    }

    private func status(of result: RefLookup) -> Status {
        func ago(_ date: Date) -> String { date.formatted(.relative(presentation: .named)) }
        switch DeviceStanding(lookup: result, installBan: installBan) {
        case .unbanPending:
            return Status(title: Text("Unban pending"), symbol: "clock.badge.checkmark", color: .orange,
                          detail: "It gets back in the next time it opens the app.", isPendingUnban: true)
        case .unbanned(let at):
            return Status(title: Text("Unbanned"), symbol: "checkmark.circle.fill", color: .green,
                          detail: "The unban took effect \(ago(at)).")
        case .banned:
            // One device: in Spanish not the plural of the list's name.
            let banned = String(localized: "Banned (device status)", defaultValue: "Banned",
                                comment: "Status of one device: it is banned")
            return Status(title: Text(banned), symbol: "nosign", color: .red,
                          detail: "Blocked from the next time it opens the app.", isBlocked: true)
        case .noActivity where installHash == nil:
            // Without its install ID nothing says it is free: Unban also clears Apple's flag.
            // But a code that opened nothing is most often a mistyped one.
            return Status(title: Text("No recent activity"), symbol: "questionmark.circle", color: .secondary,
                          detail: "No device with this code opened the app in the last 30 days. Check each character with the user before you unban.",
                          isBlocked: true, isUnknown: true)
        case .noActivity:
            return Status(title: Text("No recent activity"), symbol: "questionmark.circle", color: .secondary,
                          detail: "No device with this install ID has opened the app in the last 30 days. Check the ID before you ban it.")
        case .blocked(let lastAt):
            return Status(title: Text("Blocked"), symbol: "nosign", color: .red, detail: "Last blocked \(ago(lastAt)).", isBlocked: true)
        case .allowed(let lastAt):
            return Status(title: Text("Allowed"), symbol: "checkmark.circle", color: .green, detail: "Last seen \(ago(lastAt)).")
        }
    }

    // MARK: Actions

    private func load() async {
        guard let app else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            async let lookup = session.client.lookup(app: app, ref: ref)
            if let installHash {
                installBan = try await session.client.lookup(app: app, kind: .install, identifier: .hash(installHash)).banned
            }
            result = try await lookup
            error = nil
            // What changed above changed here too: the pages read start over.
            await history?.reload()
        } catch is CancellationError {
        } catch {
            self.error = ErrorText.message(for: error)
        }
    }

    /// The first page repeats the checks already shown, and replaces them.
    private func showHistory() async {
        guard let app else { return }
        let client = session.client
        let ref = ref
        let paginator = Paginator<Check> { try await client.checks(app: app, ref: ref, limit: 100, cursor: $0) }
        history = paginator
        await paginator.loadNext()
    }

    /// The full unban, by support code; with the install hash too when it is known, so that row
    /// leaves the list at once.
    private func unban() async {
        guard let app else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let request = installHash.map { UnbanRequest(app: app, ref: ref, kind: .install, identifier: .hash($0)) }
                ?? UnbanRequest(app: app, ref: ref)
            _ = try await session.client.unban(request)
            actionError = nil
            session.noteChange()
            // The button goes away and the status changes above it: say what happened.
            AccessibilityNotification.Announcement(
                String(localized: "Unbanned. It gets back in the next time it opens the app.")
            ).post()
        } catch is CancellationError {
        } catch {
            actionError = ErrorText.message(for: error)
        }
    }
}
