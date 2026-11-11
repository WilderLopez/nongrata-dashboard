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
                TextField(byHash ? "Hash" : "Value", text: $text, axis: .vertical)
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(1...4)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit { Task { await lookUp() } }
                Toggle("I have the hash, not the value", isOn: $byHash)
            } footer: {
                if byHash {
                    Text("The 64-character hash, as it appears in the ban list or the Worker’s logs.")
                } else {
                    ValueFooter(kind: kind, text: text)
                }
            }
            Section {
                Button {
                    Task { await lookUp() }
                } label: {
                    if isLoading {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text("Look Up").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(input == nil || isLoading)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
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
        .toolbar {
            if session.canModify {
                ToolbarItem(placement: .primaryAction) {
                    Button("Ban…", systemImage: "nosign") {
                        banTarget = BanTarget(kind: kind, identifier: input)
                    }
                }
            }
        }
        .onChange(of: kind) { result = nil }
        .onChange(of: byHash) { result = nil }
        .onChange(of: text) { result = nil }
        .sheet(item: $banTarget, onDismiss: refresh) { BanSheet(session: session, target: $0) }
        .sheet(item: $unbanTarget, onDismiss: refresh) { UnbanSheet(session: session, target: $0) }
    }

    @ViewBuilder
    private func resultSection(_ result: HashLookup) -> some View {
        Section {
            if let ban = result.banned {
                Label("This identifier is banned", systemImage: "nosign")
                    .font(.headline)
                    .foregroundStyle(.red)
                LabeledContent("Since") { Text(ban.createdAt, format: .dateTime.day().month().year().hour().minute()) }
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
                    .font(.headline)
                    .foregroundStyle(.green)
                if session.canModify {
                    Button("Ban…", systemImage: "nosign") {
                        banTarget = BanTarget(kind: kind, identifier: .hash(result.hash))
                    }
                }
            }
            if kind == .install, let ref = SupportCode.ref(installHash: result.hash) {
                NavigationLink(value: Destination.device(ref: ref)) {
                    LabeledContent("Device") { SupportCodeText(ref: ref, font: .system(.body, design: .monospaced)) }
                }
            }
        } header: {
            Text("Result")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if let ban = result.banned { Text(ban.reason.explanation) }
                Text(verbatim: "SHA-256: \(result.hash)")
                    .font(.system(.caption2, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
    }

    private func refresh() {
        if result != nil { Task { await lookUp() } }
    }

    private func lookUp() async {
        guard let app, let input else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            result = try await session.client.lookup(app: app, kind: kind, identifier: input)
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = ErrorText.message(for: error)
        }
    }
}
