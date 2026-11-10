// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

struct BanTarget: Identifiable, Hashable {
    var kind: IdentifierKind
    var hash: String
    var id: String { hash }
}

struct UnbanTarget: Identifiable, Hashable {
    var ref: String?
    var kind: IdentifierKind?
    var hash: String?
    var id: String { ref ?? hash ?? "" }
}

/// Ban one identifier: confirmation, then Face ID or Touch ID (asked by the key store).
struct BanSheet: View {
    let session: WorkerSession
    let app: String
    var target: BanTarget?

    @Environment(\.dismiss) private var dismiss
    @State private var kind: IdentifierKind = .idfv
    @State private var byHash = false
    @State private var identifier = ""
    @State private var note = ""
    @State private var isConfirming = false
    @State private var isWorking = false
    @State private var error: String?

    private var input: IdentifierInput? {
        let text = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if byHash { return SupportCode.isHash(text.lowercased()) ? .hash(text.lowercased()) : nil }
        return text.isEmpty ? nil : .value(text)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Kind", selection: $kind) {
                        ForEach(IdentifierKind.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                    Toggle("I have the hash, not the value", isOn: $byHash)
                    TextField(byHash ? "Hash" : "Value", text: $identifier, axis: .vertical)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                } footer: {
                    if byHash {
                        Text("64 lowercase hexadecimal characters.")
                    } else {
                        Text("The Worker hashes the value with this app’s prefix and keeps only the hash.")
                    }
                }
                Section("Note") {
                    TextField("Why (optional, at most 500 characters)", text: $note, axis: .vertical)
                        .lineLimit(2...5)
                        .onChange(of: note) { if note.count > 500 { note = String(note.prefix(500)) } }
                }
                if let error {
                    Section { ErrorBanner(message: error) }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Ban in \(app)")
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
                            .disabled(input == nil)
                    }
                }
            }
            .confirmationDialog("Ban this identifier in \(app)?", isPresented: $isConfirming, titleVisibility: .visible) {
                Button("Ban", role: .destructive) { Task { await ban() } }
            } message: {
                Text("Devices that carry it are blocked on their next check, and the ban spreads to their other identifiers. You will be asked to confirm with Face ID, Touch ID or your passcode.")
            }
            .interactiveDismissDisabled(isWorking)
        }
        .onAppear {
            if let target {
                kind = target.kind
                byHash = true
                identifier = target.hash
            }
        }
    }

    private func ban() async {
        guard let input else { return }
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

/// Unban a device by its support code (complete unban on its next check), or one identifier.
struct UnbanSheet: View {
    let session: WorkerSession
    let app: String
    var target: UnbanTarget?

    private enum Mode: Hashable { case device, identifier }

    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode = .device
    @State private var refText = ""
    @State private var kind: IdentifierKind = .idfv
    @State private var byHash = false
    @State private var identifier = ""
    @State private var isConfirming = false
    @State private var isWorking = false
    @State private var error: String?
    @State private var result: String?

    private var request: UnbanRequest? {
        switch mode {
        case .device:
            guard let ref = SupportCode.normalize(refText) else { return nil }
            return UnbanRequest(app: app, ref: ref)
        case .identifier:
            let text = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
            let input: IdentifierInput?
            if byHash {
                input = SupportCode.isHash(text.lowercased()) ? .hash(text.lowercased()) : nil
            } else {
                input = text.isEmpty ? nil : .value(text)
            }
            guard let input else { return nil }
            return UnbanRequest(app: app, kind: kind, identifier: input)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Unban", selection: $mode) {
                    Text("A device").tag(Mode.device)
                    Text("One identifier").tag(Mode.identifier)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                switch mode {
                case .device:
                    Section {
                        TextField("Support code", text: $refText, prompt: Text("7F3A9C21"))
                            .font(.system(.title3, design: .monospaced))
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.characters)
                            #endif
                    } footer: {
                        Text("On its next check the device is fully unbanned: its DeviceCheck bit is cleared and every identifier it carries is removed from the list.")
                    }
                case .identifier:
                    Section {
                        Picker("Kind", selection: $kind) {
                            ForEach(IdentifierKind.allCases) { Text($0.title).tag($0) }
                        }
                        Toggle("I have the hash, not the value", isOn: $byHash)
                        TextField(byHash ? "Hash" : "Value", text: $identifier, axis: .vertical)
                            .font(.system(.body, design: .monospaced))
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                    } footer: {
                        Text("Removes only this hash, for example the iCloud account of two people who share one.")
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
            .navigationTitle("Unban in \(app)")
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
                                .disabled(request == nil)
                        }
                    }
                }
            }
            .confirmationDialog("Unban in \(app)?", isPresented: $isConfirming, titleVisibility: .visible) {
                Button("Unban") { Task { await unban() } }
            } message: {
                Text("You will be asked to confirm with Face ID, Touch ID or your passcode.")
            }
            .interactiveDismissDisabled(isWorking)
        }
        .onAppear {
            guard let target else { return }
            if let ref = target.ref {
                mode = .device
                refText = ref
            } else if let hash = target.hash {
                mode = .identifier
                kind = target.kind ?? .idfv
                byHash = true
                identifier = hash
            }
        }
    }

    private func unban() async {
        guard let request else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let response = try await session.client.unban(request)
            session.noteChange()
            if response.unbanScheduled == true {
                result = String(localized: "Unban scheduled. It completes on the device’s next check.")
            } else if response.removed == true {
                result = String(localized: "Removed from the list.")
            } else {
                result = String(localized: "That hash was not in the list.")
            }
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = ErrorText.message(for: error)
        }
    }
}
