// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// One device, found by the support code its suspended screen shows: is it blocked, and the
/// button to unban it.
struct DeviceView: View {
    let session: WorkerSession
    let ref: String

    @State private var result: RefLookup?
    @State private var error: String?
    @State private var isLoading = false
    @State private var isConfirmingUnban = false
    @State private var isUnbanning = false
    @State private var unbanError: String?

    private var app: String? { session.currentApp?.name }

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    SupportCodeText(ref: ref, font: .system(.largeTitle, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                    if let result {
                        StatusLine(status: status(of: result))
                    } else if isLoading {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            } footer: {
                if let result { Text(status(of: result).detail) }
            }
            if let error {
                Section { ErrorBanner(message: error) { Task { await load() } } }
            }
            if let result {
                if session.canModify { unbanSection(result) }
                checksSection(result)
            }
        }
        .navigationTitle("Device")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button("Copy Code", systemImage: "doc.on.doc") { Clipboard.copy(ref) }
            }
        }
        .task(id: "\(app ?? "")#\(session.changeCount)") { await load() }
        .refreshable { await load() }
        .confirmationDialog("Unban this device?", isPresented: $isConfirmingUnban, titleVisibility: .visible) {
            Button("Unban") { Task { await unban() } }
        } message: {
            Text("The device is let back in the next time it opens the app, and every identifier it carries leaves the ban list. You will confirm with Face ID, Touch ID or your passcode.")
        }
    }

    // MARK: Sections

    @ViewBuilder
    private func unbanSection(_ result: RefLookup) -> some View {
        Section {
            if isUnbanning {
                HStack { Spacer(); ProgressView(); Spacer() }
            } else if result.unban != nil, result.unban?.consumedAt == nil {
                Label("Unban pending", systemImage: "clock.badge.checkmark")
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    isConfirmingUnban = true
                } label: {
                    Label("Unban This Device", systemImage: "lock.open")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            if let unbanError {
                ErrorBanner(message: unbanError)
            }
        } footer: {
            if result.unban == nil || result.unban?.consumedAt != nil {
                Text("Unbanning works even if this device is not on the list anymore: it also clears Apple’s DeviceCheck flag.")
            }
        }
    }

    @ViewBuilder
    private func checksSection(_ result: RefLookup) -> some View {
        Section {
            if result.checks.isEmpty {
                Text("No activity from this device in the last 30 days.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(result.checks) { CheckRow(check: $0, showsRef: false) }
            }
        } header: {
            Text("Recent checks")
        } footer: {
            if result.checks.isEmpty {
                Text("If the user was blocked recently, check the code: it is 8 letters and digits, and belongs to one app.")
            }
        }
    }

    // MARK: Status

    private struct Status {
        var title: LocalizedStringKey
        var symbol: String
        var color: Color
        var detail: LocalizedStringKey
    }

    private struct StatusLine: View {
        let status: Status

        var body: some View {
            Label(status.title, systemImage: status.symbol)
                .font(.headline)
                .foregroundStyle(status.color)
        }
    }

    private func status(of result: RefLookup) -> Status {
        // A consumed unban stays on record: once the device checks in after it (banned again,
        // say), that check tells its state.
        if let unban = result.unban,
           unban.consumedAt == nil || result.checks.first.map({ $0.createdAt <= unban.consumedAt! }) ?? true
        {
            if let consumed = unban.consumedAt {
                let when = consumed.formatted(.relative(presentation: .named))
                return Status(title: "Unbanned", symbol: "checkmark.circle.fill", color: .green,
                              detail: "The unban took effect \(when).")
            }
            return Status(title: "Unban pending", symbol: "clock.badge.checkmark", color: .orange,
                          detail: "The device will be let in the next time it opens the app.")
        }
        guard let last = result.checks.first else {
            return Status(title: "No recent activity", symbol: "questionmark.circle", color: .secondary,
                          detail: "This device has not checked in during the last 30 days.")
        }
        let when = last.createdAt.formatted(.relative(presentation: .named))
        if last.blocked {
            return Status(title: "Blocked", symbol: "nosign", color: .red,
                          detail: "Last blocked \(when).")
        }
        return Status(title: "Allowed", symbol: "checkmark.circle", color: .green,
                      detail: "Not blocked. Last seen \(when).")
    }

    // MARK: Actions

    private func load() async {
        guard let app else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            result = try await session.client.lookup(app: app, ref: ref)
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = ErrorText.message(for: error)
        }
    }

    private func unban() async {
        guard let app else { return }
        isUnbanning = true
        defer { isUnbanning = false }
        do {
            _ = try await session.client.unban(UnbanRequest(app: app, ref: ref))
            unbanError = nil
            session.noteChange()
            await load()
        } catch is CancellationError {
        } catch {
            unbanError = ErrorText.message(for: error)
        }
    }
}
