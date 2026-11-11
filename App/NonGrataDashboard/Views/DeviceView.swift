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

    /// Unban whatever keeps it out; ban it when it is in and its install ID is known.
    private func action(for result: RefLookup) -> Action? {
        let status = status(of: result)
        if status.isPendingUnban { return nil }
        if status.isBlocked { return .unban }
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
        // A consumed unban stays on record: once the device checks in after it (banned again,
        // say), that check tells its state.
        if let unban = result.unban,
           unban.consumedAt == nil || result.checks.first.map({ $0.createdAt <= unban.consumedAt! }) ?? true
        {
            guard let consumed = unban.consumedAt else {
                return Status(title: "Unban pending", symbol: "clock.badge.checkmark", color: .orange,
                              detail: "It gets back in the next time it opens the app. Its automatic bans are removed then.",
                              isPendingUnban: true)
            }
            if installBan == nil {
                let when = consumed.formatted(.relative(presentation: .named))
                return Status(title: "Unbanned", symbol: "checkmark.circle.fill", color: .green,
                              detail: "The unban took effect \(when).")
            }
        }
        let last = result.checks.first
        if installBan != nil, last?.blocked != true {
            return Status(title: "Banned", symbol: "nosign", color: .red,
                          detail: "Blocked from the next time it opens the app.", isBlocked: true)
        }
        guard let last else {
            // Without its install ID nothing says it is free: Unban also clears Apple's flag.
            return Status(title: "No recent activity", symbol: "questionmark.circle", color: .secondary,
                          detail: "No checks in the last 30 days.", isBlocked: installHash == nil)
        }
        let when = last.createdAt.formatted(.relative(presentation: .named))
        if last.blocked {
            return Status(title: "Blocked", symbol: "nosign", color: .red, detail: "Last blocked \(when).", isBlocked: true)
        }
        return Status(title: "Allowed", symbol: "checkmark.circle", color: .green, detail: "Last seen \(when).")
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
