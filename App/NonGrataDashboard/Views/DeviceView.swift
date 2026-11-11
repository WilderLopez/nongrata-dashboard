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

    private var app: String? { session.currentApp?.name }

    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    SupportCodeText(ref: ref, font: .system(.largeTitle, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                    if let result {
                        let status = status(of: result)
                        Label(status.title, systemImage: status.symbol)
                            .font(.headline)
                            .foregroundStyle(status.color)
                        Text(status.detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        if status.isBlocked, let last = result.checks.first, let why = CheckRow.reason(last) {
                            why.font(.caption).foregroundStyle(.secondary)
                        }
                    } else if isLoading {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } footer: {
                // The Worker keeps no identifier of a device it lets in, and the 8 characters
                // of a support code are not the hash a ban needs.
                if let result, session.canModify, action(for: result) == nil {
                    Text("To ban it, find it by its install ID. A support code alone cannot ban a device.")
                }
            }
            if let error {
                Section { ErrorBanner(message: error) { Task { await load() } } }
            }
            if let result {
                if session.canModify, let action = action(for: result) { actionSection(action) }
                checksSection(result)
            }
        }
        .navigationTitle("Device")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: "\(app ?? "")#\(session.changeCount)") { await load() }
        .refreshable { await load() }
        .confirmationDialog("Unban this device?", isPresented: $isConfirmingUnban, titleVisibility: .visible) {
            Button("Unban") { Task { await unban() } }
        } message: {
            Text("It gets back in the next time it opens the app.")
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

    @ViewBuilder
    private func actionSection(_ action: Action) -> some View {
        Section {
            if isWorking {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                switch action {
                case .unban:
                    ProminentRowButton(action: { isConfirmingUnban = true }) {
                        Label("Unban This Device", systemImage: "lock.open")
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

    private func checksSection(_ result: RefLookup) -> some View {
        Section("Recent checks") {
            if result.checks.isEmpty {
                Text("None in the last 30 days.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(result.checks) { CheckRow(check: $0, showsRef: false) }
            }
        }
    }

    // MARK: Status

    private struct Status {
        var title: LocalizedStringKey
        var symbol: String
        var color: Color
        var detail: LocalizedStringKey
        /// Something keeps it out (or would, in observation mode): Unban is the action.
        var isBlocked = false
        var isPendingUnban = false
    }

    private func status(of result: RefLookup) -> Status {
        func ago(_ date: Date) -> String { date.formatted(.relative(presentation: .named)) }
        switch DeviceStanding(lookup: result, installBan: installBan) {
        case .unbanPending:
            return Status(title: "Unban pending", symbol: "clock.badge.checkmark", color: .orange,
                          detail: "It gets back in the next time it opens the app.", isPendingUnban: true)
        case .unbanned(let at):
            return Status(title: "Unbanned", symbol: "checkmark.circle.fill", color: .green,
                          detail: "The unban took effect \(ago(at)).")
        case .banned:
            return Status(title: "Banned", symbol: "nosign", color: .red,
                          detail: "Blocked from the next time it opens the app.", isBlocked: true)
        case .noActivity:
            // Without its install ID nothing says it is free: Unban also clears Apple's flag.
            return Status(title: "No recent activity", symbol: "questionmark.circle", color: .secondary,
                          detail: "No checks in the last 30 days.", isBlocked: installHash == nil)
        case .blocked(let lastAt):
            return Status(title: "Blocked", symbol: "nosign", color: .red, detail: "Last blocked \(ago(lastAt)).", isBlocked: true)
        case .allowed(let lastAt):
            return Status(title: "Allowed", symbol: "checkmark.circle", color: .green, detail: "Last seen \(ago(lastAt)).")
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
        } catch is CancellationError {
        } catch {
            self.error = ErrorText.message(for: error)
        }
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
        } catch is CancellationError {
        } catch {
            actionError = ErrorText.message(for: error)
        }
    }
}
