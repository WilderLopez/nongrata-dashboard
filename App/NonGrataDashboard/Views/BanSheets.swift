// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// What the Ban sheet starts with. `identifier` may be empty: then the form is blank.
struct BanTarget: Identifiable, Hashable {
    var kind: IdentifierKind
    var identifier: IdentifierInput?
    var id: String { "\(kind.rawValue):\(String(describing: identifier))" }
}

/// What the Unban sheet unbans: one identifier of the current app.
struct UnbanTarget: Identifiable, Hashable {
    var kind: IdentifierKind
    var identifier: IdentifierInput
    var id: String { "\(kind.rawValue):\(String(describing: identifier))" }
}

/// Ban one identifier: confirmation, then Face ID or Touch ID (asked by the key store).
struct BanSheet: View {
    let session: WorkerSession
    var target: BanTarget?

    @Environment(\.dismiss) private var dismiss
    @State private var kind: IdentifierKind = .install
    @State private var byHash = false
    @State private var text = ""
    @State private var note = ""
    @State private var isConfirming = false
    @State private var isWorking = false
    @State private var error: String?

    private var app: String? { session.currentApp?.name }

    private var input: IdentifierInput? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if byHash { return SupportCode.isHash(value.lowercased()) ? .hash(value.lowercased()) : nil }
        return value.isEmpty ? nil : .value(value)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $kind) {
                        ForEach(IdentifierKind.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                    TextField(byHash ? "Hash" : "Value", text: $text, axis: .vertical)
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(1...4)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    Toggle("I have the hash, not the value", isOn: $byHash)
                } footer: {
                    if byHash {
                        Text("The 64-character hash, as it appears in the ban list or the Worker’s logs.")
                    } else {
                        ValueFooter(kind: kind, text: text)
                    }
                }
                Section {
                    TextField("Why? For example: chargeback fraud", text: $note, axis: .vertical)
                        .lineLimit(2...5)
                        .onChange(of: note) { if note.count > 500 { note = String(note.prefix(500)) } }
                } header: {
                    Text("Note")
                } footer: {
                    Text("Optional. Only administrators see it.")
                }
                if let error {
                    Section { ErrorBanner(message: error) }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(app.map { String(localized: "Ban in \($0)") } ?? String(localized: "Ban"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking {
                        ProgressView()
                    } else {
                        Button("Ban") { isConfirming = true }
                            .disabled(input == nil || app == nil)
                    }
                }
            }
            .confirmationDialog("Ban this identifier?", isPresented: $isConfirming, titleVisibility: .visible) {
                Button("Ban", role: .destructive) { Task { await ban() } }
            } message: {
                Text("Devices that carry it are blocked the next time the app checks with the Worker: at launch, or when it comes back to the screen after a while (6 hours by default). The ban spreads to their other identifiers. You will confirm with Face ID, Touch ID or your passcode.")
            }
            .interactiveDismissDisabled(isWorking)
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 420)
        #endif
        .onAppear {
            guard let target else { return }
            kind = target.kind
            switch target.identifier {
            case .hash(let hash)?:
                byHash = true
                text = hash
            case .value(let value)?:
                byHash = false
                text = value
            case nil:
                break
            }
        }
    }

    private func ban() async {
        guard let input, let app else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            _ = try await session.client.ban(BanRequest(app: app, kind: kind, identifier: input,
                                                        note: note.trimmingCharacters(in: .whitespacesAndNewlines)))
            session.noteChange()
            dismiss()
        } catch is CancellationError {
        } catch {
            self.error = ErrorText.message(for: error)
        }
    }
}

/// Unban one identifier. The hash of an `install` also unbans its whole device by its support
/// code; any other identifier is removed alone.
struct UnbanSheet: View {
    let session: WorkerSession
    let target: UnbanTarget

    @Environment(\.dismiss) private var dismiss
    @State private var isConfirming = false
    @State private var isWorking = false
    @State private var error: String?
    @State private var result: String?

    private var app: String? { session.currentApp?.name }

    /// Set when this unbans the whole device too.
    private var deviceRef: String? {
        app.flatMap { UnbanRequest.identifier(app: $0, kind: target.kind, target.identifier).ref }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Type") { Label(target.kind.title, systemImage: target.kind.symbol) }
                    switch target.identifier {
                    case .hash(let hash): LabeledContent("Hash") { CodeText(text: hash) }
                    case .value(let value): LabeledContent("Value") { CodeText(text: value) }
                    }
                    if let deviceRef {
                        LabeledContent("Support code") { SupportCodeText(ref: deviceRef, font: .system(.body, design: .monospaced)) }
                    }
                } footer: {
                    if let deviceRef {
                        Text("This is the device’s install ID, so the whole device is unbanned: \(deviceRef). On its next check Apple’s flag is cleared and every identifier it carries leaves the list.")
                    } else {
                        Text("Removes only this identifier from the list. That alone does not free a device that is blocked: Apple’s flag stays set and the device adds its identifiers back on its next check. To free a whole device, unban it by its support code.")
                    }
                }
                if let error {
                    Section { ErrorBanner(message: error) }
                }
                if let result {
                    Section { Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(app.map { String(localized: "Unban in \($0)") } ?? String(localized: "Unban"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(result == nil ? "Cancel" : "Done") { dismiss() }
                }
                if result == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        if isWorking {
                            ProgressView()
                        } else {
                            Button("Unban") { isConfirming = true }
                                .disabled(app == nil)
                        }
                    }
                }
            }
            .confirmationDialog("Unban this identifier?", isPresented: $isConfirming, titleVisibility: .visible) {
                Button("Unban") { Task { await unban() } }
            } message: {
                Text("You will confirm with Face ID, Touch ID or your passcode.")
            }
            .interactiveDismissDisabled(isWorking)
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 320)
        #endif
    }

    private func unban() async {
        guard let app else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let response = try await session.client.unban(.identifier(app: app, kind: target.kind, target.identifier))
            session.noteChange()
            if response.unbanScheduled == true {
                result = String(localized: "Unbanned. The device is let back in on its next check.")
            } else {
                result = response.removed == true
                    ? String(localized: "Removed from the ban list.")
                    : String(localized: "It was not on the ban list.")
            }
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = ErrorText.message(for: error)
        }
    }
}

/// Footer of a value field: what the type is, and a warning when the value looks like a support
/// code or a hash, which would be hashed as if it were the identifier and never match.
struct ValueFooter: View {
    let kind: IdentifierKind
    let text: String

    var body: some View {
        switch SupportCode.shape(of: text) {
        case .supportCode where kind != .user:
            Label("This looks like a support code. To find or unban a device by it, use “Find a device” on the home screen.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        case .hash:
            Label("This looks like a hash. Turn on “I have the hash”, or it will be hashed again and match nothing.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        default:
            Text(kind.explanation) + Text(verbatim: " ") + Text("The Worker hashes the value and never stores it.")
        }
    }
}
