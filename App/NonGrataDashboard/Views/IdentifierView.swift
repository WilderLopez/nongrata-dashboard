// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// Look up one identifier (a value from your backend or logs, or its hash), then ban or unban it.
/// With `account`, the screen of that one account: nothing to type, and it loads by itself.
struct IdentifierView: View {
    let session: WorkerSession
    /// The hash of a user ID, when the screen was opened for that account.
    let account: String?

    @State private var kind: IdentifierKind
    @State private var text = ""
    @State private var result: HashLookup?
    @State private var error: String?
    @State private var isLoading = false
    @State private var banTarget: BanTarget?
    @State private var unbanTarget: UnbanTarget?
    @State private var outcome: String?
    /// What the result on screen was looked up as.
    @State private var lookedUp: IdentifierInput?
    /// A user ID with the shape of a hash, waiting for the person to say which it is.
    @State private var hashOrUserID: HashOrUserID?
    @FocusState private var isFocused: Bool

    init(session: WorkerSession, account: String? = nil) {
        self.session = session
        self.account = account
        _kind = State(initialValue: account == nil ? .install : .user)
    }

    private var app: String? { session.currentApp?.name }

    /// A pasted hash is looked up as a hash: as a value the Worker would hash it again and
    /// answer that it is not banned.
    private var entry: IdentifierEntry { IdentifierEntry(kind: kind, text: text) }

    var body: some View {
        Form {
            if account == nil { entrySection }
            if let error {
                // An account's screen asked by itself: it can ask again.
                Section { ErrorBanner(message: error, retry: account.map { hash in { Task { await lookUp(as: .hash(hash)) } } }) }
            }
            if let result {
                resultSection(result)
                if kind == .user { devicesSection(result) }
            } else if account != nil, isLoading {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(account == nil ? Text("Look Up an Identifier") : Text("Account"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .hidesKeyboard { isFocused = false }
        .onChange(of: kind) { clear() }
        .onChange(of: text) { clear() }
        .task(id: "\(app ?? "")#\(session.changeCount)") {
            // Its devices change with what is done on their screens.
            if let account { await lookUp(as: .hash(account), keepsOutcome: true) }
        }
        .asksHashOrUserID($hashOrUserID) { chosen in
            Task { await lookUp(as: chosen) }
        }
        .sheet(item: $banTarget, onDismiss: refresh) { BanSheet(session: session, target: $0) }
        .confirmationDialog(Unbanning.title(unbanTarget, app: app),
                            isPresented: Binding(get: { unbanTarget != nil }, set: { if !$0 { unbanTarget = nil } }),
                            titleVisibility: .visible, presenting: unbanTarget) { target in
            Button("Unban") { Task { await unban(target) } }
        } message: { target in
            Unbanning.message(target, app: app)
        }
    }

    private var entrySection: some View {
        Section {
            Picker("Type", selection: $kind) {
                ForEach(IdentifierKind.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            HStack {
                // A prompt, not a label: on the Mac a label is drawn beside an empty field.
                TextField(kind.placeholder, text: $text, prompt: Text(kind.placeholder))
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                    .font(.system(.body, design: .monospaced))
                    .focused($isFocused)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    #endif
                    .onSubmit { submit() }
                if isLoading {
                    ProgressView()
                } else {
                    GoButton(label: "Look Up") { submit() }
                        .disabled(entry.input == nil && !entry.needsChoice)
                }
            }
        } footer: {
            IdentifierFooter(kind: kind, text: text)
        }
    }

    /// The devices an account was used on. Without the field the Worker does not keep them:
    /// when it says it could, how to turn that on.
    @ViewBuilder
    private func devicesSection(_ result: HashLookup) -> some View {
        if let devices = result.devices {
            Section {
                if devices.isEmpty {
                    Text("No device was seen with this account.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(devices) { device in
                        NavigationLink(value: Destination.device(ref: device.ref, installHash: device.installHash)) {
                            LinkedDeviceRow(device: device, isObserving: session.currentApp?.enforce == false)
                        }
                        .contextMenu {
                            Button("Copy Support Code", systemImage: "doc.on.doc") { Clipboard.copy(device.ref) }
                        }
                    }
                }
            } header: {
                Text("Devices")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if devices.isEmpty {
                        Text("The Worker remembers a device for 180 days after the account was last used on it.")
                    } else {
                        Text("The devices this account was used on. A ban of the account blocks each of them the next time it opens the app.")
                    }
                    if result.devicesMore == true {
                        Text("Only the 100 used most recently are listed.")
                    }
                }
            }
        } else if let app = session.currentApp, app.linkUsers == false {
            Section {
            } footer: {
                // The Worker's variable, as the Worker reads it (`/apps` lowercases the suffix).
                let variable = Text(verbatim: "LINK_USERS_\(app.name.uppercased())")
                    .font(.system(.footnote, design: .monospaced))
                Text("To see the devices an account is used on, set \(variable) to true in the Worker and deploy it again.")
            }
        }
    }

    @ViewBuilder
    private func resultSection(_ result: HashLookup) -> some View {
        Section {
            if let outcome {
                StatusLabel(title: Text(outcome), systemImage: "checkmark.circle.fill", color: .green)
            } else if let ban = result.banned {
                let when = ban.createdAt.formatted(.relative(presentation: .named))
                StatusLabel(title: Text(String(localized: "Banned (when) %@", defaultValue: "Banned \(when)",
                                               comment: "Status of a looked-up identifier, then a relative date: Banned yesterday")),
                            systemImage: "nosign", color: .red)
                LabeledContent("Origin") { Text(ban.reason.title) }
                if let note = ban.note, !note.isEmpty {
                    LabeledContent("Note", value: note)
                }
                if session.canModify {
                    Button("Unban…", systemImage: "lock.open") {
                        unbanTarget = .identifier(ban.kind, .hash(ban.hash))
                    }
                }
            } else {
                StatusLabel(title: Text("Not banned"), systemImage: "checkmark.circle", color: .green)
                if session.canModify {
                    Button("Ban…", systemImage: "nosign", role: .destructive) {
                        banTarget = BanTarget(kind: kind, identifier: .hash(result.hash))
                    }
                }
            }
            if kind == .install, let ref = SupportCode.ref(installHash: result.hash) {
                NavigationLink(value: Destination.device(ref: ref, installHash: result.hash)) {
                    LabeledContent("Device") { SupportCodeText(ref: ref, font: .system(.body, design: .monospaced)) }
                }
            }
            DisclosureGroup("Hash") {
                CodeText(text: result.hash)
                    .contextMenu {
                        Button("Copy Hash", systemImage: "doc.on.doc") { Clipboard.copy(result.hash) }
                    }
            }
        } footer: {
            // Where Ban or Unban would be.
            if !session.canModify, outcome == nil { ReadOnlyNote() }
        }
    }

    private func clear() {
        result = nil
        lookedUp = nil
        outcome = nil
        error = nil
    }

    private func refresh() {
        if result != nil, let lookedUp { Task { await lookUp(as: lookedUp) } }
    }

    private func submit() {
        if case .hashOrUserID(let hash, let value) = entry {
            hashOrUserID = HashOrUserID(hash: hash, value: value)
        } else {
            Task { await lookUp() }
        }
    }

    /// `keepsOutcome`: a reload the screen did by itself leaves what the last action said.
    private func lookUp(as chosen: IdentifierInput? = nil, keepsOutcome: Bool = false) async {
        guard let app, let input = chosen ?? entry.input, !isLoading else { return }
        isFocused = false
        isLoading = true
        defer { isLoading = false }
        do {
            result = try await session.client.lookup(app: app, kind: kind, identifier: input)
            lookedUp = input
            if !keepsOutcome { outcome = nil }
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = ErrorText.message(for: error)
        }
    }

    private func unban(_ target: UnbanTarget) async {
        do {
            let message = try await Unbanning.run(target, in: session)
            await lookUp(as: lookedUp)
            outcome = message
        } catch is CancellationError {
        } catch {
            self.error = ErrorText.message(for: error)
        }
    }
}
