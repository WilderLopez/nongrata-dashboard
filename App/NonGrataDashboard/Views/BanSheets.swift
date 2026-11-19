// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// What the Ban sheet starts with. `identifier` may be empty: then the form is blank.
struct BanTarget: Identifiable, Hashable {
    var kind: IdentifierKind
    var identifier: IdentifierInput?
    var id: String { "\(kind.rawValue):\(String(describing: identifier))" }
}

/// What an unban removes in the current app: one identifier (the hash of an `install` also
/// unbans its whole device by its support code), or a row of the banned list.
enum UnbanTarget: Identifiable, Hashable {
    case identifier(IdentifierKind, IdentifierInput)
    case row(BanGroup)

    var id: String {
        switch self {
        case .identifier(let kind, let identifier): "\(kind.rawValue):\(String(describing: identifier))"
        case .row(let group): group.id
        }
    }

    func request(app: String) -> UnbanRequest {
        switch self {
        case .identifier(let kind, let identifier): .identifier(app: app, kind: kind, identifier)
        case .row(let group): group.unbanRequest(app: app)
        }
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
    @State private var text = ""
    @State private var note = ""
    @State private var isWorking = false
    @State private var error: String?
    /// The device's pending unban this ban would cancel, waiting for the second confirmation.
    @State private var unbanToCancel: PendingUnban?
    /// A user ID with the shape of a hash, waiting for the person to say which it is.
    @State private var hashOrUserID: HashOrUserID?
    @FocusState private var focus: Field?

    private var app: String? { session.currentApp?.name }

    /// The identifier was chosen before (a device, a looked-up result): only the note is asked.
    private var isPrefilled: Bool { target?.identifier != nil }

    /// A pasted hash goes out as a hash: as a value the Worker would hash it again and the ban
    /// would never match.
    private var entry: IdentifierEntry { IdentifierEntry(kind: kind, text: text) }

    /// What goes out: the identifier chosen before, as it was chosen, or what the text is.
    private var input: IdentifierInput? { target?.identifier ?? entry.input }

    /// A typed user ID with the shape of a hash: the person says which it is first.
    private var needsChoice: Bool { !isPrefilled && entry.needsChoice }

    var body: some View {
        NavigationStack {
            Form {
                if isPrefilled {
                    Section {
                        LabeledContent("Type") { KindValue(kind: kind) }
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
                    VStack(alignment: .leading, spacing: 6) {
                        Text("The note is optional. Only administrators see it.")
                        if kind == .icloud || kind == .user {
                            Text("The ban starts the next time the app is opened. From then on it covers every device this account is used on, not only this identifier.")
                        } else {
                            Text("The ban starts the next time the app is opened. From then on it covers the whole device, not only this identifier.")
                        }
                        if session.currentApp?.enforce == false {
                            Text("Blocking is off for this app: the ban is recorded, but the device still gets in.")
                        }
                    }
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
                        Button("Ban") {
                            if needsChoice, case .hashOrUserID(let hash, let value) = entry {
                                hashOrUserID = HashOrUserID(hash: hash, value: value)
                            } else {
                                Task { await ban() }
                            }
                        }
                        .disabled((input == nil && !needsChoice) || app == nil)
                    }
                }
            }
            .hidesKeyboard { focus = nil }
            .interactiveDismissDisabled(isWorking)
            .confirmationDialog("Cancel its pending unban?",
                                isPresented: Binding(get: { unbanToCancel != nil }, set: { if !$0 { unbanToCancel = nil } }),
                                titleVisibility: .visible) {
                Button("Ban and Cancel the Unban", role: .destructive) { Task { await ban(cancellingUnban: true) } }
            } message: {
                Text("This device was unbanned and has not opened the app since. Banning it now cancels that unban: it stays blocked.")
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 360)
        #endif
        .asksHashOrUserID($hashOrUserID) { chosen in
            Task { await ban(as: chosen) }
        }
        .onAppear {
            guard let target else {
                focus = .value
                return
            }
            kind = target.kind
            switch target.identifier {
            case .hash(let hash)?:
                text = hash
            case .value(let value)?:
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
            // A prompt, not a label: on the Mac a label is drawn beside an empty field.
            TextField(kind.placeholder, text: $text, prompt: Text(kind.placeholder))
                .labelsHidden()
                .multilineTextAlignment(.leading)
                .font(.system(.body, design: .monospaced))
                .focused($focus, equals: .value)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .submitLabel(.next)
                #endif
                .onSubmit { focus = .note }
        } footer: {
            IdentifierFooter(kind: kind, text: text)
        }
    }

    /// The sheet is the first confirmation. A ban that would cancel a pending unban (the Worker
    /// keeps the last decision) is checked for first and asks a second time.
    private func ban(as chosen: IdentifierInput? = nil, cancellingUnban: Bool = false) async {
        guard let input = chosen ?? self.input, let app, !isWorking else { return }
        focus = nil
        isWorking = true
        defer { isWorking = false }
        do {
            if kind == .install, !cancellingUnban,
               let pending = try await session.client.pendingUnban(app: app, install: input) {
                error = nil
                unbanToCancel = pending
                return
            }
            _ = try await session.client.ban(BanRequest(app: app, kind: kind, identifier: input,
                                                        note: note.trimmingCharacters(in: .whitespacesAndNewlines)))
            session.noteChange()
            // The sheet closes on a list that may look the same: say what happened.
            AccessibilityNotification.Announcement(
                session.currentApp?.enforce == false
                    ? String(localized: "Banned. Blocking is off, so it still gets in.")
                    : String(localized: "Banned. It is blocked the next time it opens the app.")
            ).post()
            dismiss()
        } catch is CancellationError {
        } catch {
            self.error = ErrorText.message(for: error)
        }
    }
}

/// Unbanning an identifier or a row of the banned list, shared by the screens that offer it: the confirmation's words, the
/// request, and the outcome in words.
@MainActor
enum Unbanning {
    /// Names what is unbanned, so a swipe on the wrong row of a long list shows before it counts.
    /// On the Look Up screen the identifier is on screen above the dialog.
    static func title(_ target: UnbanTarget?, app: String?) -> Text {
        guard let target, let app else { return Text(verbatim: "") }
        if let ref = target.request(app: app).ref { return Text("Unban device \(ref)?") }
        guard case .row(let group) = target else { return Text("Unban this identifier?") }
        return Text("Unban \(group.newest.kind.name) \(String(group.newest.hash.prefix(12)))…?")
    }

    static func message(_ target: UnbanTarget, app: String?) -> Text {
        guard let ref = app.flatMap({ target.request(app: $0).ref }) else {
            return Text("Only this identifier leaves the list. A blocked device stays blocked: to free it, unban it by its support code.")
        }
        if case .row = target { return Text("It gets back in the next time it opens the app.") }
        return Text("This install ID belongs to device \(ref), so the whole device is unbanned. It gets back in the next time it opens the app.")
    }

    /// Runs the unban and says what happened.
    static func run(_ target: UnbanTarget, in session: WorkerSession) async throws -> String {
        guard let app = session.currentApp?.name else { throw CancellationError() }
        let response = try await session.client.unban(target.request(app: app))
        session.noteChange()
        let outcome = if response.unbanScheduled == true {
            String(localized: "Unbanned. The device gets back in the next time it opens the app.")
        } else if response.removed == true {
            String(localized: "Removed from the ban list.")
        } else {
            String(localized: "It was not on the ban list.")
        }
        // A row leaves the list or a button gives way to this text: say it aloud too.
        AccessibilityNotification.Announcement(outcome).post()
        return outcome
    }
}

/// Footer of an identifier field: what the type is, and a warning when the value looks like a
/// support code or a hash, which would be hashed as if it were the identifier and never match.
struct IdentifierFooter: View {
    let kind: IdentifierKind
    let text: String

    var body: some View {
        switch IdentifierEntry(kind: kind, text: text) {
        case .supportCode:
            Label("This looks like a support code. Enter it in Find a device, on Home.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        case .hash:
            Text("This is a hash, so it is used as it is.")
        case .hashOrUserID:
            Text("This could be a hash or a user ID: you will be asked which.")
        case .empty, .value:
            VStack(alignment: .leading, spacing: 6) {
                Text(kind.explanation)
                if kind == .user {
                    // The Worker hashes a user ID as it comes: "Ana42" and "ana42" are two IDs.
                    Text("Paste it exactly as your app sends it: capital and small letters count.")
                }
                Text("Its hash works too: paste it as it is.")
            }
        }
    }
}

/// The two readings of 64 hex characters typed as a user ID.
struct HashOrUserID: Identifiable, Hashable {
    var hash: String
    var value: String
    var id: String { value }
}

extension View {
    /// Asks which one it is. Nothing is sent until the person says: a hash sent as a value is
    /// hashed again, and a user ID sent as a hash is not hashed at all.
    func asksHashOrUserID(_ choice: Binding<HashOrUserID?>, onChoice: @escaping (IdentifierInput) -> Void) -> some View {
        confirmationDialog("Is this a user ID or a hash?",
                           isPresented: Binding(get: { choice.wrappedValue != nil }, set: { if !$0 { choice.wrappedValue = nil } }),
                           titleVisibility: .visible, presenting: choice.wrappedValue) { choice in
            Button("It Is a Hash") { onChoice(.hash(choice.hash)) }
            Button("It Is the User ID") { onChoice(.value(choice.value)) }
        } message: { _ in
            Text("It has 64 characters, like the hashes in the ban list. If you copied it from the ban list or the logs, it is a hash. If it comes from your own accounts, it is a user ID.")
        }
    }
}
