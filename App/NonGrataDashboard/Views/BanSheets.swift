// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// What the Ban sheet starts with. `identifier` may be empty: then the form is blank.
struct BanTarget: Identifiable, Hashable {
    var kind: IdentifierKind
    var identifier: IdentifierInput?
    var id: String { "\(kind.rawValue):\(String(describing: identifier))" }
}

/// What an unban removes: one identifier of the current app. The hash of an `install` also
/// unbans its whole device by its support code.
struct UnbanTarget: Identifiable, Hashable {
    var kind: IdentifierKind
    var identifier: IdentifierInput
    var id: String { "\(kind.rawValue):\(String(describing: identifier))" }

    /// The support code of the device this unbans as a whole, if it does.
    func deviceRef(app: String) -> String? {
        UnbanRequest.identifier(app: app, kind: kind, identifier).ref
    }
}

/// Ban one identifier. The sheet is the confirmation; Face ID or Touch ID is asked by the key
/// store when the request is signed.
struct BanSheet: View {
    let session: WorkerSession
    var target: BanTarget?

    private enum Field { case value, note }

    @Environment(\.dismiss) private var dismiss
    @State private var kind: IdentifierKind = .install
    @State private var byHash = false
    @State private var text = ""
    @State private var note = ""
    @State private var isWorking = false
    @State private var error: String?
    @FocusState private var focus: Field?

    private var app: String? { session.currentApp?.name }

    /// The identifier was chosen before (a device, a looked-up result): only the note is asked.
    private var isPrefilled: Bool { target?.identifier != nil }

    private var input: IdentifierInput? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if byHash { return SupportCode.isHash(value.lowercased()) ? .hash(value.lowercased()) : nil }
        return value.isEmpty ? nil : .value(value)
    }

    var body: some View {
        NavigationStack {
            Form {
                if isPrefilled {
                    Section {
                        LabeledContent("Type") { Label(kind.title, systemImage: kind.symbol) }
                        if kind == .install, let ref = SupportCode.ref(installHash: text) {
                            LabeledContent("Support code") { SupportCodeText(ref: ref) }
                        } else {
                            CodeText(text: text)
                        }
                    }
                } else {
                    identifierSection
                }
                Section {
                    TextField("Note, for example: chargeback fraud", text: $note, axis: .vertical)
                        .lineLimit(1...4)
                        .focused($focus, equals: .note)
                        .onChange(of: note) { if note.count > 500 { note = String(note.prefix(500)) } }
                } footer: {
                    Text("Optional, only administrators see it. The device is blocked the next time it checks in, along with its other identifiers.")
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
                        Button("Ban") { Task { await ban() } }
                            .disabled(input == nil || app == nil)
                    }
                }
            }
            .hidesKeyboard { focus = nil }
            .interactiveDismissDisabled(isWorking)
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 360)
        #endif
        .onAppear {
            guard let target else {
                focus = .value
                return
            }
            kind = target.kind
            switch target.identifier {
            case .hash(let hash)?:
                byHash = true
                text = hash
            case .value(let value)?:
                byHash = false
                text = value
            case nil:
                focus = .value
            }
        }
    }

    private var identifierSection: some View {
        Section {
            Picker("Type", selection: $kind) {
                ForEach(IdentifierKind.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            TextField(byHash ? "Hash" : "Value", text: $text)
                .font(.system(.body, design: .monospaced))
                .focused($focus, equals: .value)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .submitLabel(.next)
                #endif
                .onSubmit { focus = .note }
            Toggle("I have the hash, not the value", isOn: $byHash)
        } footer: {
            IdentifierFooter(kind: kind, text: text, byHash: byHash)
        }
    }

    private func ban() async {
        guard let input, let app else { return }
        focus = nil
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

/// Unbanning one identifier, shared by the screens that offer it: the confirmation's words, the
/// request, and the outcome in words.
@MainActor
enum Unbanning {
    static func title(_ target: UnbanTarget?, app: String?) -> Text {
        guard let target else { return Text(verbatim: "") }
        return app.flatMap(target.deviceRef(app:)) != nil ? Text("Unban this device?") : Text("Unban this identifier?")
    }

    static func message(_ target: UnbanTarget, app: String?) -> Text {
        if let ref = app.flatMap(target.deviceRef(app:)) {
            return Text("This is device \(ref)’s install ID, so the whole device is unbanned. It gets back in on its next check, and its automatic bans are removed then.")
        }
        return Text("Only this identifier leaves the list. A blocked device stays blocked: to free it, unban it by its support code.")
    }

    /// Runs the unban and says what happened.
    static func run(_ target: UnbanTarget, in session: WorkerSession) async throws -> String {
        guard let app = session.currentApp?.name else { throw CancellationError() }
        let response = try await session.client.unban(.identifier(app: app, kind: target.kind, target.identifier))
        session.noteChange()
        if response.unbanScheduled == true {
            return String(localized: "Unbanned. The device gets back in on its next check, and its automatic bans are removed then.")
        }
        return response.removed == true
            ? String(localized: "Removed from the ban list.")
            : String(localized: "It was not on the ban list.")
    }
}

/// Footer of an identifier field: what the type is, and a warning when the value looks like a
/// support code or a hash, which would be hashed as if it were the identifier and never match.
struct IdentifierFooter: View {
    let kind: IdentifierKind
    let text: String
    let byHash: Bool

    var body: some View {
        if byHash {
            Text("The 64-character hash from the ban list or the Worker’s logs.")
        } else {
            switch SupportCode.shape(of: text) {
            case .supportCode where kind != .user:
                Label("This looks like a support code. Find it on the home screen instead.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            case .hash:
                Label("This looks like a hash. Turn on “I have the hash”.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            default:
                Text(kind.explanation)
            }
        }
    }
}
