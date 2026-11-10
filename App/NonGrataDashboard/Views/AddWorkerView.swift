// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// Pairing (DEVICE-PAIRING.md section 2), from the device's side: get the link (QR or paste),
/// show the Worker's host, claim, show the verification code, wait for the admin to approve.
struct AddWorkerView: View {
    let initialLink: String?

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private enum Step {
        case enter
        case confirm(PairingLink)
        case claiming(PairingLink)
        case waiting(PairedWorker)
        case done(PairedWorker)
        /// The pairing was rejected in the CLI or expired; key and entry are already gone.
        case ended(String)
    }

    @State private var step: Step = .enter
    @State private var linkText = ""
    @State private var linkError: String?
    @State private var claimError: String?
    @State private var deviceName = ThisDevice.defaultName
    @State private var isScanning = false
    #if DEBUG
    @State private var isUsingToken = false
    #endif

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .enter: enterStep
                case .confirm(let link): confirmStep(link)
                case .claiming(let link): claimingStep(link)
                case .waiting(let worker):
                    PendingApprovalView(worker: worker, onApproved: { step = .done($0) }, onEnded: { message in
                        model.reload()
                        step = .ended(message)
                    })
                case .done(let worker): doneStep(worker)
                case .ended(let message): endedStep(message)
                }
            }
            .navigationTitle("Add Worker")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    switch step {
                    case .done: EmptyView()
                    case .ended: Button("Close") { dismiss() }
                    default: Button("Cancel") { cancel() }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
        .onAppear {
            if let initialLink, case .enter = step {
                linkText = initialLink
                accept(initialLink)
            }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $isScanning) {
            ScannerSheet { code in
                isScanning = false
                linkText = code
                accept(code)
            }
        }
        #endif
        #if DEBUG
        .sheet(isPresented: $isUsingToken) {
            DebugTokenView { worker in
                isUsingToken = false
                model.didSave(worker)
                dismiss()
            }
        }
        #endif
    }

    // MARK: Steps

    private var enterStep: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("On your computer, run:")
                    Text("pnpm ng pair app=<your app> role=admin")
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                    Text("Then scan the QR code it shows, or paste the link under it.")
                }
                .padding(.vertical, 4)
            }
            #if os(iOS)
            if QRScannerView.isAvailable {
                Section {
                    Button("Scan QR Code", systemImage: "qrcode.viewfinder") { isScanning = true }
                }
            }
            #endif
            Section {
                TextField("nongrata://pair?…", text: $linkText, axis: .vertical)
                    .font(.system(.footnote, design: .monospaced))
                    .lineLimit(2...6)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                HStack {
                    PasteButton(payloadType: String.self) { strings in
                        guard let first = strings.first else { return }
                        Task { @MainActor in
                            linkText = first
                            accept(first)
                        }
                    }
                    Spacer()
                    Button("Continue") { accept(linkText) }
                        .disabled(linkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let linkError {
                    Label(linkError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            } header: {
                Text("Pairing link")
            } footer: {
                Text("Pairing needs a NonGrata Worker version that supports it.")
            }
            #if DEBUG
            Section("Debug builds only") {
                Button("Connect With Admin Token…", systemImage: "key") { isUsingToken = true }
            }
            #endif
        }
        .formStyle(.grouped)
    }

    private func confirmStep(_ link: PairingLink) -> some View {
        Form {
            Section {
                VStack(alignment: .center, spacing: 12) {
                    Image(systemName: "server.rack")
                        .font(.largeTitle)
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    Text("You are pairing with")
                        .foregroundStyle(.secondary)
                    Text(link.host)
                        .font(.system(.title2, design: .monospaced).weight(.semibold))
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.6)
                        .lineLimit(3)
                        .textSelection(.enabled)
                        .accessibilityLabel(Text("Worker address \(link.host)"))
                    Badge(text: link.role.title, color: link.role == .admin ? .red : .blue)
                        .accessibilityHint("The role the Worker gives this device is confirmed after pairing.")
                    ExpiryText(expiresAt: link.expiresAt)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } footer: {
                Text("Continue only if this is your Worker’s address. A link that points somewhere else could show you fake data.")
            }
            if link.isLocalHTTP {
                Section {
                    Label("A development Worker on this machine, over plain HTTP. Use it only with wrangler dev.",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
            Section("This device") {
                TextField("Name", text: $deviceName)
            }
            if let claimError {
                Section { ErrorBanner(message: claimError) }
            }
            Section {
                Button("Pair This Device") { Task { await claim(link) } }
                    .frame(maxWidth: .infinity)
                    .disabled(deviceName.trimmingCharacters(in: .whitespaces).isEmpty || link.expiresAt <= .now)
                Button("Use Another Link") {
                    step = .enter
                    linkText = ""
                    claimError = nil
                }
                .frame(maxWidth: .infinity)
            } footer: {
                Text("A new key is created in this device’s Secure Enclave. You will be asked to confirm with Face ID, Touch ID or your passcode.")
            }
        }
        .formStyle(.grouped)
    }

    private func claimingStep(_ link: PairingLink) -> some View {
        VStack(spacing: 16) {
            ProgressView()
            Text("Pairing with \(link.host)…")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func doneStep(_ worker: PairedWorker) -> some View {
        ContentUnavailableView {
            Label("Paired", systemImage: "checkmark.seal.fill")
                .foregroundStyle(.green)
        } description: {
            Text("This device can now administer \(worker.host).")
        } actions: {
            Button("Done") {
                model.didSave(worker)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func endedStep(_ message: String) -> some View {
        ContentUnavailableView {
            Label("Not Paired", systemImage: "xmark.seal")
                .foregroundStyle(.red)
        } description: {
            Text(message)
        } actions: {
            Button("Use Another Link") {
                linkText = ""
                step = .enter
            }
            .buttonStyle(.borderedProminent)
        }
    }

    // MARK: Actions

    private func accept(_ text: String) {
        do {
            let link = try PairingLink(parsing: text)
            linkError = nil
            claimError = nil
            step = .confirm(link)
        } catch {
            linkError = ErrorText.message(for: error)
        }
    }

    private func claim(_ link: PairingLink) async {
        step = .claiming(link)
        let service = PairingService(transport: model.env.transport, keyStore: model.env.keyStore, store: model.env.workerStore)
        do {
            let worker = try await service.claim(link, deviceName: deviceName, platform: ThisDevice.platform)
            // The secret is not kept anywhere once claimed.
            linkText = ""
            model.didSave(worker, select: false)
            step = .waiting(worker)
        } catch {
            claimError = ErrorText.message(for: error)
            step = .confirm(link)
        }
    }

    private func cancel() {
        if case .waiting(let worker) = step {
            Task { try? await model.remove(worker, revoke: false) }
        }
        dismiss()
    }
}

/// The verification code and the wait for approval. Shown after a claim, and for a Worker that
/// is still pending when the app is opened again.
struct PendingApprovalView: View {
    let worker: PairedWorker
    var onApproved: ((PairedWorker) -> Void)?
    /// The pairing was rejected or expired (key and entry already deleted). Without it, the
    /// message goes to the app's notice.
    var onEnded: ((String) -> Void)?

    @Environment(AppModel.self) private var model
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Text("Verification code")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text(PairingCrypto.formatted(worker.pendingVerificationCode ?? ""))
                .font(.system(size: 56, weight: .bold, design: .monospaced))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .textSelection(.enabled)
                .accessibilityLabel(Text("Verification code \(spokenCode)"))
            Text("Check that the terminal shows the same code, then approve it there. Never approve a code you did not expect.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 420)
            if let until = worker.pendingUntil, error == nil {
                ExpiryText(expiresAt: until)
            }
            if let error {
                ErrorBanner(message: error)
                    .frame(maxWidth: 420)
                HStack {
                    Button("Try Again") {
                        self.error = nil
                        attempt += 1
                    }
                    .buttonStyle(.bordered)
                    Button("Remove", role: .destructive) {
                        Task { try? await model.remove(worker, revoke: false) }
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Waiting for approval…")
                }
                .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(worker.host)
        .task(id: attempt) { await wait() }
    }

    /// Digits one by one, so VoiceOver reads "1 2 3 4 5 6" and not a number.
    private var spokenCode: String {
        (worker.pendingVerificationCode ?? "").map(String.init).joined(separator: " ")
    }

    private func wait() async {
        guard let deviceID = worker.deviceID, let tag = worker.keyTag else { return }
        let env = model.env
        let client = AdminClient(baseURL: worker.url, transport: env.transport,
                                 authenticator: DeviceSignatureAuthenticator(deviceID: deviceID, keyTag: tag, keyStore: env.keyStore))
        let service = PairingService(transport: env.transport, keyStore: env.keyStore, store: env.workerStore)
        do {
            let active = try await service.waitForApproval(of: worker, client: client)
            if let onApproved {
                onApproved(active)
            } else {
                model.didSave(active)
            }
        } catch is CancellationError {
        } catch let error as PairingError where error != .verificationCodeMismatch {
            // Rejected in the CLI, or expired: PairingService already deleted the key and entry.
            let message = ErrorText.message(for: error)
            if let onEnded {
                onEnded(message)
            } else {
                model.reload()
                model.notice = message
            }
        } catch {
            self.error = ErrorText.message(for: error)
        }
    }
}

/// "Expires in 4:59", counting down; "Expired" once past.
struct ExpiryText: View {
    let expiresAt: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Group {
                if expiresAt > context.date {
                    HStack(spacing: 4) {
                        Text("Expires in")
                        Text(timerInterval: context.date...expiresAt, countsDown: true)
                            .monospacedDigit()
                    }
                } else {
                    Text("Expired").foregroundStyle(.red)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }
}
