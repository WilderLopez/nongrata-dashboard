// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// Look up one identifier (a value from your backend or logs, or its hash), then ban or unban it.
struct IdentifierView: View {
    let session: WorkerSession

    @State private var kind: IdentifierKind = .install
    @State private var byHash = false
    @State private var text = ""
    @State private var result: HashLookup?
    @State private var error: String?
    @State private var isLoading = false
    @State private var banTarget: BanTarget?
    @State private var unbanTarget: UnbanTarget?
    @State private var outcome: String?
    @FocusState private var isFocused: Bool

    private var app: String? { session.currentApp?.name }

    private var input: IdentifierInput? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if byHash { return SupportCode.isHash(value.lowercased()) ? .hash(value.lowercased()) : nil }
        return value.isEmpty ? nil : .value(value)
    }

    var body: some View {
        Form {
            Section {
                Picker("Type", selection: $kind) {
                    ForEach(IdentifierKind.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                HStack {
                    TextField(byHash ? "Hash" : "Value", text: $text)
                        .font(.system(.body, design: .monospaced))
                        .focused($isFocused)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .submitLabel(.search)
                        #endif
                        .onSubmit { Task { await lookUp() } }
                    if isLoading {
                        ProgressView()
                    } else {
                        Button {
                            Task { await lookUp() }
                        } label: {
                            Image(systemName: "arrow.right.circle.fill").font(.title2)
                        }
                        .buttonStyle(.borderless)
                        .disabled(input == nil)
                        .accessibilityLabel("Look Up")
                    }
                }
                Toggle("I have the hash, not the value", isOn: $byHash)
            } footer: {
                IdentifierFooter(kind: kind, text: text, byHash: byHash)
            }
            if let error {
                Section { ErrorBanner(message: error) }
            }
            if let result { resultSection(result) }
        }
        .formStyle(.grouped)
        .navigationTitle("Identifier")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .hidesKeyboard { isFocused = false }
        .onChange(of: kind) { clear() }
        .onChange(of: byHash) { clear() }
        .onChange(of: text) { clear() }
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
                Label(outcome, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else if let ban = result.banned {
                Label("Banned \(Text(ban.createdAt, format: .relative(presentation: .named)))", systemImage: "nosign")
                    .foregroundStyle(.red)
                LabeledContent("Origin") { Text(ban.reason.title) }
                if let note = ban.note, !note.isEmpty {
                    LabeledContent("Note", value: note)
                }
                if session.canModify {
                    Button("Unban…", systemImage: "lock.open") {
                        unbanTarget = UnbanTarget(kind: ban.kind, identifier: .hash(ban.hash))
                    }
                }
            } else {
                Label("Not banned", systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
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
        }
    }

    private func clear() {
        result = nil
        outcome = nil
        error = nil
    }

    private func refresh() {
        if result != nil { Task { await lookUp() } }
    }

    private func lookUp() async {
        guard let app, let input, !isLoading else { return }
        isFocused = false
        isLoading = true
        defer { isLoading = false }
        do {
            result = try await session.client.lookup(app: app, kind: kind, identifier: input)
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
            await lookUp()
            outcome = message
        } catch is CancellationError {
        } catch {
            self.error = ErrorText.message(for: error)
        }
    }
}
