// Copyright (c) 2026 Wilder Lopez. MIT License.

#if DEBUG
import NonGrataAdminKit
import SwiftUI

/// DEBUG ONLY. Connect to a Worker with its `ADMIN_TOKEN`, to try the app against a Worker that
/// does not support pairing yet. Release builds do not have this screen: the token can do
/// everything in that Worker and does not belong on a phone.
struct DebugTokenView: View {
    let onSave: (PairedWorker) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var urlText = (Bundle.main.object(forInfoDictionaryKey: "NonGrataDebugWorkerURL") as? String) ?? ""
    @State private var token = ""
    @State private var appsText = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Debug builds only. The token can ban and unban anyone in this Worker. Prefer pairing.",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                Section("Worker") {
                    TextField("https://nongrata-myapp.example.workers.dev", text: $urlText)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                    SecureField("Admin token", text: $token)
                }
                Section {
                    TextField("myapp, myapp-beta", text: $appsText)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                } header: {
                    Text("Apps")
                } footer: {
                    Text("Used only if the Worker cannot list its apps (versions before pairing).")
                }
                if let error {
                    Section { ErrorBanner(message: error) }
                }
            }
            .formStyle(.grouped)
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
            .navigationTitle("Admin Token")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
            }
        }
    }

    /// HTTPS, or plain HTTP to this machine for `wrangler dev`.
    private func origin() -> URL? {
        guard let c = URLComponents(string: urlText.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = c.host, !host.isEmpty, let scheme = c.scheme?.lowercased() else { return nil }
        let isLocal = host == "localhost" || host == "127.0.0.1"
        guard scheme == "https" || (scheme == "http" && isLocal) else { return nil }
        var origin = URLComponents()
        origin.scheme = scheme
        origin.host = host.lowercased()
        origin.port = c.port
        return origin.url
    }

    private func save() {
        guard let url = origin() else {
            error = String(localized: "Enter an HTTPS address (or http://localhost for wrangler dev).")
            return
        }
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else {
            error = String(localized: "Enter the admin token.")
            return
        }
        let apps = appsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let worker = PairedWorker(url: url, credential: .adminToken, addedAt: .now, knownApps: apps.isEmpty ? nil : apps)
        do {
            try model.env.workerStore.setAdminToken(trimmedToken, for: worker.id)
            try model.env.workerStore.save(worker)
            onSave(worker)
        } catch {
            self.error = ErrorText.message(for: error)
        }
    }
}
#endif
