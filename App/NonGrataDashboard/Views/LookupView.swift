// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// Look up a device by the support code its block screen shows, or one identifier.
struct LookupView: View {
    let session: WorkerSession
    let app: String

    private enum Mode: Hashable { case ref, identifier }

    @State private var mode: Mode = .ref
    @State private var refText = ""
    @State private var kind: IdentifierKind = .idfv
    @State private var byHash = false
    @State private var identifier = ""
    @State private var refResult: RefLookup?
    @State private var hashResult: HashLookup?
    @State private var error: String?
    @State private var isLoading = false
    @State private var unbanTarget: UnbanTarget?
    @State private var banTarget: BanTarget?

    var body: some View {
        Form {
            Picker("Look up by", selection: $mode) {
                Text("Support code").tag(Mode.ref)
                Text("Identifier").tag(Mode.identifier)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch mode {
            case .ref: refSection
            case .identifier: identifierSection
            }

            if isLoading {
                ProgressView().frame(maxWidth: .infinity)
            }
            if let error {
                ErrorBanner(message: error)
            }
            if mode == .ref, let refResult { refResultSections(refResult) }
            if mode == .identifier, let hashResult { hashResultSection(hashResult) }
        }
        .formStyle(.grouped)
        .navigationTitle("Look Up")
        .onChange(of: mode) { error = nil }
        .sheet(item: $unbanTarget, onDismiss: { Task { await lookUp() } }) { UnbanSheet(session: session, app: app, target: $0) }
        .sheet(item: $banTarget, onDismiss: { Task { await lookUp() } }) { BanSheet(session: session, app: app, target: $0) }
    }

    private var normalizedRef: String? { SupportCode.normalize(refText) }

    private var refSection: some View {
        Section {
            TextField("Support code", text: $refText, prompt: Text("7F3A9C21"))
                .font(.system(.title3, design: .monospaced))
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.characters)
                #endif
                .onSubmit { Task { await lookUp() } }
            Button("Look Up") { Task { await lookUp() } }
                .disabled(normalizedRef == nil || isLoading)
        } footer: {
            Text("The 8-character code the app shows on its suspended screen.")
        }
    }

    private var identifierSection: some View {
        Section {
            Picker("Kind", selection: $kind) {
                ForEach(IdentifierKind.allCases) { Text($0.title).tag($0) }
            }
            Toggle("I have the hash, not the value", isOn: $byHash)
            TextField(byHash ? "Hash" : "Value", text: $identifier)
                .font(.system(.body, design: .monospaced))
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .onSubmit { Task { await lookUp() } }
            Button("Look Up") { Task { await lookUp() } }
                .disabled(identifierInput == nil || isLoading)
        } footer: {
            Text("A raw value is hashed by the Worker and never stored.")
        }
    }

    private var identifierInput: IdentifierInput? {
        let text = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if byHash { return SupportCode.isHash(text.lowercased()) ? .hash(text.lowercased()) : nil }
        return text.isEmpty ? nil : .value(text)
    }

    @ViewBuilder
    private func refResultSections(_ result: RefLookup) -> some View {
        Section("Unban") {
            if let unban = result.unban {
                if let consumed = unban.consumedAt {
                    LabeledContent("Completed") { Text(consumed, format: .dateTime) }
                } else {
                    LabeledContent("Scheduled") { Text(unban.createdAt, format: .dateTime) }
                    Text("The device is unbanned on its next check.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("No unban scheduled.").foregroundStyle(.secondary)
            }
            if session.canModify {
                Button("Unban This Device…", systemImage: "arrow.uturn.backward") {
                    unbanTarget = UnbanTarget(ref: result.ref)
                }
            }
        }
        Section("Last checks") {
            if result.checks.isEmpty {
                Text("This device has not checked in during the last 30 days.").foregroundStyle(.secondary)
            }
            ForEach(result.checks) { CheckRow(check: $0) }
        }
    }

    @ViewBuilder
    private func hashResultSection(_ result: HashLookup) -> some View {
        Section("Result") {
            CodeText(text: result.hash)
            if let ban = result.banned {
                LabeledContent("Banned") { Badge(text: ban.reason.title, color: .red) }
                LabeledContent("Since") { Text(ban.createdAt, format: .dateTime) }
                if let note = ban.note { LabeledContent("Note", value: note) }
                if session.canModify {
                    Button("Unban…", systemImage: "arrow.uturn.backward") {
                        unbanTarget = UnbanTarget(kind: ban.kind, hash: ban.hash)
                    }
                }
            } else {
                Label("Not banned", systemImage: "checkmark.circle").foregroundStyle(.green)
                if session.canModify {
                    Button("Ban…", systemImage: "nosign") {
                        banTarget = BanTarget(kind: kind, hash: result.hash)
                    }
                }
            }
        }
    }

    private func lookUp() async {
        error = nil
        isLoading = true
        defer { isLoading = false }
        do {
            switch mode {
            case .ref:
                guard let ref = normalizedRef else { return }
                refText = ref
                refResult = try await session.client.lookup(app: app, ref: ref)
            case .identifier:
                guard let input = identifierInput else { return }
                hashResult = try await session.client.lookup(app: app, kind: kind, identifier: input)
            }
        } catch is CancellationError {
        } catch {
            self.error = ErrorText.message(for: error)
        }
    }
}
