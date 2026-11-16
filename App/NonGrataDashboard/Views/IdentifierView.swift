// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// Look up one identifier (a value from your backend or logs, or its hash), then ban or unban it.
struct IdentifierView: View {
    let session: WorkerSession

    @State private var kind: IdentifierKind = .install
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

    private var app: String? { session.currentApp?.name }

    /// A pasted hash is looked up as a hash: as a value the Worker would hash it again and
    /// answer that it is not banned.
    private var entry: IdentifierEntry { IdentifierEntry(kind: kind, text: text) }

    var body: some View {
        Form {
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
            if let error {
                Section { ErrorBanner(message: error) }
            }
            if let result { resultSection(result) }
        }
        .formStyle(.grouped)
        .navigationTitle("Look Up an Identifier")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .hidesKeyboard { isFocused = false }
        .onChange(of: kind) { clear() }
        .onChange(of: text) { clear() }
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

    private func lookUp(as chosen: IdentifierInput? = nil) async {
        guard let app, let input = chosen ?? entry.input, !isLoading else { return }
        isFocused = false
        isLoading = true
        defer { isLoading = false }
        do {
            result = try await session.client.lookup(app: app, kind: kind, identifier: input)
            lookedUp = input
            outcome = nil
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
