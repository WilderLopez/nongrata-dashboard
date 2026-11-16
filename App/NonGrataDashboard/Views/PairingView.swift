// Copyright (c) 2026 Wilder Lopez. MIT License.

import NonGrataAdminKit
import SwiftUI

/// Pairing (DEVICE-PAIRING.md section 2), from the device's side, in three steps: get the link
/// (QR or paste), check the Worker's address and claim, then compare the verification code with
/// the terminal and wait for the approval.
struct PairingView: View {
    let initialLink: String?
    /// DEBUG screenshots: start at the verification step with this pending Worker.
    var demoPending: PairedWorker?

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
    @State private var isConfirmingStop = false
    @FocusState private var focus: Field?
    private enum Field { case link, name }
    /// Without a camera to scan with (a Mac, the Simulator), the link field is open from the start.
    @State private var isPasting = {
        #if os(iOS)
        !QRScannerView.isAvailable
        #else
        true
        #endif
    }()
    /// Not a word to translate: the shape of the link.
    private let linkPlaceholder: String = "nongrata://pair?…"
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
                    }, onStopped: { dismiss() })
                case .done(let worker): doneStep(worker)
                case .ended(let message): endedStep(message)
                }
            }
            .navigationTitle("Connect a Worker")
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
        .frame(minWidth: 500, minHeight: 560)
        #endif
        .onAppear {
            if let demoPending, case .enter = step {
                step = .waiting(demoPending)
            } else if let initialLink, case .enter = step {
                linkText = initialLink
                accept(initialLink)
            }
        }
        // A link opened while the sheet is already up (on the Mac, from the terminal it said to use).
        .onChange(of: initialLink) { _, link in
            guard let link, case .enter = step else { return }
            linkText = link
            accept(link)
        }
        .confirmationDialog("Stop this pairing?", isPresented: $isConfirmingStop, titleVisibility: .visible) {
            Button("Stop Pairing", role: .destructive) { stopPairing() }
        } message: {
            Text("The key is deleted. Cancel the pairing in the terminal too.")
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

    // MARK: Step 1: get the link

    private var enterStep: some View {
        Form {
            Section {
                StepHeader(step: 1, total: 3, title: "Get a pairing code")
                    .listRowSeparator(.hidden)
                VStack(alignment: .leading, spacing: 10) {
                    Text("On the computer where NonGrata is set up, in its folder, run:")
                    Text(verbatim: "pnpm ng pair role=admin")
                        .font(.system(.callout, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                        .textSelection(.enabled)
                    Text("It shows a QR code and a link. They are valid for 10 minutes.")
                        .foregroundStyle(.secondary)
                    Text("Someone else set up NonGrata? Ask them to run it and show you the code. They approve this device at the end.")
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
                .padding(.vertical, 4)
            }
            #if os(iOS)
            if QRScannerView.isAvailable {
                Section {
                    ProminentRowButton(action: { isScanning = true }) {
                        Label("Scan QR Code", systemImage: "qrcode.viewfinder")
                    }
                }
            }
            #endif
            Section {
                if isPasting || !linkText.isEmpty {
                    // A prompt, not a label: a Mac form puts a label beside the field.
                    TextField(text: $linkText, prompt: Text(verbatim: linkPlaceholder), axis: .vertical) {
                        Text(verbatim: linkPlaceholder)
                    }
                    .labelsHidden()
                    .font(.system(.footnote, design: .monospaced))
                    .lineLimit(2...6)
                    .focused($focus, equals: .link)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit { accept(linkText) }
                    if linkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        // The system's button: one click, and no question about reading the clipboard.
                        PasteButton(payloadType: String.self, onPaste: Self.onPaste { link in
                            linkText = link
                            accept(link)
                        })
                    } else {
                        Button("Continue") { accept(linkText) }
                            .keyboardShortcut(.defaultAction)
                    }
                } else {
                    Button("Paste the Link Instead", systemImage: "doc.on.clipboard") { isPasting = true }
                }
                if let linkError {
                    ErrorBanner(message: linkError)
                }
            } footer: {
                #if os(macOS)
                Text("Copy the link the terminal shows and paste it here.")
                #else
                Text("Use the link when scanning is not possible, for example on a Mac: open it, or paste it here.")
                #endif
            }
            #if DEBUG
            Section("Debug builds only") {
                Button("Connect With Admin Token…", systemImage: "key") { isUsingToken = true }
            }
            #endif
        }
        .formStyle(.grouped)
        .hidesKeyboard { focus = nil }
    }

    // MARK: Step 2: check the address and claim

    private func confirmStep(_ link: PairingLink) -> some View {
        Form {
            Section {
                StepHeader(step: 2, total: 3, title: "Check the address")
                    .listRowSeparator(.hidden)
                VStack(alignment: .center, spacing: 10) {
                    Image(systemName: "server.rack")
                        .font(.largeTitle)
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    Text("You are about to pair with")
                        .foregroundStyle(.secondary)
                    Text(link.host)
                        .font(.system(.title2, design: .monospaced).weight(.semibold))
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.6)
                        .lineLimit(3)
                        .textSelection(.enabled)
                        .accessibilityLabel(Text("Worker address \(link.host)"))
                    HStack(spacing: 6) {
                        Text(link.role.title).fontWeight(.medium)
                        Text(verbatim: "·").foregroundStyle(.tertiary)
                        Text(link.role.explanation).foregroundStyle(.secondary)
                    }
                    .font(.footnote)
                    .accessibilityElement(children: .combine)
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
            Section {
                TextField("Name", text: $deviceName)
                    .focused($focus, equals: .name)
                    #if os(iOS)
                    .submitLabel(.done)
                    #endif
            } header: {
                Text("Name of this device")
            } footer: {
                Text("How it appears in the Worker’s device list.")
            }
            if let claimError {
                Section { ErrorBanner(message: claimError) }
            }
            Section {
                ProminentRowButton(action: { Task { await claim(link) } }) {
                    Text("Pair This Device")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(deviceName.trimmingCharacters(in: .whitespaces).isEmpty || link.expiresAt <= .now)
            } footer: {
                #if os(macOS)
                Text("A key that never leaves this device is created. You will confirm with Touch ID or your password.")
                #else
                Text("A key that never leaves this device is created. You will confirm with Face ID, Touch ID or your passcode.")
                #endif
            }
            Section {
                Button("This Is Not My Worker", role: .cancel) {
                    step = .enter
                    linkText = ""
                    claimError = nil
                }
                .frame(maxWidth: .infinity)
            }
        }
        .formStyle(.grouped)
        .hidesKeyboard { focus = nil }
        // A link that expires on screen goes back to step 1 and says so, before a claim the
        // Worker would refuse.
        .task(id: link.pairingID) {
            try? await Task.sleep(for: .seconds(max(0, link.expiresAt.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            linkText = ""
            claimError = nil
            linkError = Self.expiredMessage
            step = .enter
        }
    }

    private func claimingStep(_ link: PairingLink) -> some View {
        VStack(spacing: 16) {
            ProgressView()
            Text("Pairing with \(link.host)…")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Outcome

    private func doneStep(_ worker: PairedWorker) -> some View {
        ContentUnavailableView {
            Label("Paired", systemImage: "checkmark.seal.fill")
                .foregroundStyle(.green)
        } description: {
            Text("This device now has access to \(worker.host).")
        } actions: {
            Button("Done") {
                model.didSave(worker)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
    }

    private func endedStep(_ message: String) -> some View {
        ContentUnavailableView {
            Label("Not Paired", systemImage: "xmark.seal")
                .foregroundStyle(.red)
        } description: {
            Text(message)
        } actions: {
            Button("Start Over") {
                linkText = ""
                step = .enter
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
    }

    // MARK: Actions

    private func accept(_ text: String) {
        focus = nil
        do {
            let link = try PairingLink(parsing: text)
            guard link.expiresAt > .now else {
                linkText = ""
                linkError = Self.expiredMessage
                return
            }
            linkError = nil
            claimError = nil
            step = .confirm(link)
        } catch {
            linkError = ErrorText.message(for: error)
        }
    }

    private func claim(_ link: PairingLink) async {
        focus = nil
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

    /// While the terminal waits, Cancel would throw the pairing away: it asks first.
    private func cancel() {
        if case .waiting = step {
            isConfirmingStop = true
        } else {
            dismiss()
        }
    }

    private func stopPairing() {
        if case .waiting(let worker) = step, worker.url != DemoWorker.url {
            Task { try? await model.remove(worker, revoke: false) }
        }
        dismiss()
    }

    private static var expiredMessage: String {
        String(localized: "This pairing link has expired. Run pnpm ng pair again and use the new one. If it is new, check this device’s date and time.")
    }

    /// `PasteButton` may call back off the main thread: the handler runs on it.
    private nonisolated static func onPaste(_ handle: @escaping @MainActor @Sendable (String) -> Void) -> ([String]) -> Void {
        { strings in
            guard let link = strings.first else { return }
            Task { @MainActor in handle(link) }
        }
    }
}

// MARK: - Step 3: compare the codes

/// The verification code and the wait for approval. Shown after a claim, and for a Worker that
/// is still pending when the app is opened again.
struct PendingApprovalView: View {
    let worker: PairedWorker
    var onApproved: ((PairedWorker) -> Void)?
    /// The pairing was rejected or expired (key and entry already deleted). Without it, the
    /// message goes to the app's notice.
    var onEnded: ((String) -> Void)?
    /// The person stopped the pairing from this view: the sheet around it closes.
    var onStopped: (() -> Void)?

    @Environment(AppModel.self) private var model
    @State private var error: String?
    @State private var attempt = 0
    @State private var isCancelling = false

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 6) {
                    StepHeader(step: 3, total: 3, title: "Compare the codes", centered: true)
                    // The title is cut short where the address is long; its end is what tells
                    // one Worker from another.
                    Text(worker.host)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                        .accessibilityLabel(Text("Worker address \(worker.host)"))
                }
                .padding(.top, 24)
                VerificationCodeView(code: worker.pendingVerificationCode ?? "")
                VStack(spacing: 8) {
                    Text("The terminal shows a code too.")
                        .font(.headline)
                    Text("Approve it there only if both codes match. If they differ, answer no: someone else may have used your pairing link.")
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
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
                        Button("Stop Pairing", role: .destructive) { isCancelling = true }
                            .buttonStyle(.bordered)
                    }
                } else {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Waiting for approval in the terminal…")
                    }
                    .foregroundStyle(.secondary)
                }
                if onApproved == nil && error == nil {
                    // Opened later from Home: the sheet's Cancel is not there.
                    Button("Stop Pairing", role: .destructive) { isCancelling = true }
                        .buttonStyle(.bordered)
                        .padding(.top, 8)
                }
            }
            .padding()
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(worker.host)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: attempt) { await wait() }
        .confirmationDialog("Stop this pairing?", isPresented: $isCancelling, titleVisibility: .visible) {
            Button("Stop Pairing", role: .destructive) {
                Task { try? await model.remove(worker, revoke: false) }
                onStopped?()
            }
        } message: {
            Text("The key is deleted. Cancel the pairing in the terminal too.")
        }
    }

    private func wait() async {
        #if DEBUG
        if worker.url == DemoWorker.url { return }
        #endif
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

/// The 6 digits, large, in two groups of three, the way the CLI prints them.
struct VerificationCodeView: View {
    let code: String

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(code.enumerated()), id: \.offset) { index, digit in
                if index == 3 { Spacer().frame(width: 12) }
                // Boxes that narrow down to 30 points: on a narrow screen (Display Zoom, Slide
                // Over) all six still show.
                Text(String(digit))
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(minWidth: 30, idealWidth: 48, maxWidth: 48)
                    .frame(height: 64)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Verification code \(code.map(String.init).joined(separator: " "))"))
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
