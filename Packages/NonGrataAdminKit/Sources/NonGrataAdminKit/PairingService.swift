// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation

public enum PairingError: Error, Equatable, Sendable {
    /// The Worker's verification code is not the one this device computes from its own key.
    /// Someone may have swapped the public key; the key is deleted and the admin should cancel.
    case verificationCodeMismatch
    /// The Worker no longer accepts the device (`401` on `me` while pending): the admin answered
    /// no in the CLI (which cancels the pairing), or the pairing expired. Key and entry are gone.
    case rejected
    /// The pairing's `exp` passed without approval. Key and entry are gone.
    case expired
}

/// The device side of pairing (DEVICE-PAIRING.md section 2): create the key, claim, show the
/// code, wait for approval.
@MainActor
public final class PairingService {
    /// The longest a pairing lives (DEVICE-PAIRING.md section 2.1). Caps a link's `exp`.
    public static let approvalWindow: TimeInterval = 10 * 60

    private let transport: any HTTPTransport
    private let keyStore: any SigningKeyStore
    private let store: any PairedWorkerStore
    private let now: () -> Date
    private let sleep: @MainActor (Duration) async throws -> Void
    private let makeKeyTag: () -> String

    public init(
        transport: any HTTPTransport,
        keyStore: any SigningKeyStore,
        store: any PairedWorkerStore,
        now: @escaping () -> Date = Date.init,
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        makeKeyTag: @escaping () -> String = { "nongrata-dashboard.device-key.\(UUID().uuidString)" }
    ) {
        self.transport = transport
        self.keyStore = keyStore
        self.store = store
        self.now = now
        self.sleep = sleep
        self.makeKeyTag = makeKeyTag
    }

    /// Creates the key, signs the proof (Face ID / Touch ID) and claims the pairing. On success
    /// the Worker is saved as pending, with the verification code to show.
    public func claim(_ link: PairingLink, deviceName: String, platform: DevicePlatform) async throws -> PairedWorker {
        let tag = makeKeyTag()
        let publicKey = Base64URL.encode(try keyStore.createKey(tag: tag))
        do {
            let proof = try await keyStore.sign(
                PairingCrypto.proofMessage(pairingID: link.pairingID, publicKey: publicKey), tag: tag, use: .pairing
            )
            let claim = PairingClaimRequest(
                id: link.pairingID,
                secret: link.secret,
                publicKey: publicKey,
                name: Self.truncatedName(deviceName),
                platform: platform,
                proof: Base64URL.encode(proof)
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let request = HTTPRequest(
                method: .post,
                url: link.workerURL.appending(path: "v1/pair/claim"),
                headers: ["Content-Type": "application/json", "Accept": "application/json"],
                body: try encoder.encode(claim)
            )
            let data = try await AdminClient.perform(request, on: transport)
            let response: PairingClaimResponse
            do {
                response = try JSONDecoder().decode(PairingClaimResponse.self, from: data)
            } catch {
                throw AdminError.invalidResponse
            }

            let code = PairingCrypto.verificationCode(pairingID: link.pairingID, publicKey: publicKey)
            guard response.verificationCode == code else { throw PairingError.verificationCodeMismatch }

            let claimedAt = now()
            // The role that counts is the Worker's (the link's is only a hint).
            let worker = PairedWorker(
                url: link.workerURL,
                credential: .device(deviceID: response.deviceID, role: response.role, keyTag: tag),
                addedAt: claimedAt,
                pendingVerificationCode: code,
                pendingUntil: min(link.expiresAt, claimedAt.addingTimeInterval(Self.approvalWindow))
            )
            try store.save(worker)
            return worker
        } catch {
            try? keyStore.deleteKey(tag: tag)
            throw error
        }
    }

    /// Polls `GET /v1/admin/me` until the admin approves (returns the active Worker, saved with
    /// the role `me` reports) or the pairing is gone. A `401` while pending means the admin
    /// rejected the code or the pairing expired; so does reaching `pendingUntil` (the link's
    /// `exp`). Either way this device's key and entry are deleted, as DEVICE-PAIRING.md section 2.4
    /// says. Transient errors are retried until then.
    public func waitForApproval(of worker: PairedWorker, client: AdminClient, every interval: Duration = .seconds(2)) async throws -> PairedWorker {
        while true {
            do {
                let me = try await client.me()
                if me.status == .active {
                    var active = worker
                    active.pendingVerificationCode = nil
                    active.pendingUntil = nil
                    if case .device(let id, _, let tag) = worker.credential {
                        active.credential = .device(deviceID: id, role: me.role, keyTag: tag)
                    }
                    try store.save(active)
                    return active
                }
            } catch AdminError.unauthorized {
                forget(worker)
                throw PairingError.rejected
            } catch let error as AdminError where error.isRetryable {
                // Keep polling: the phone may be offline for a moment.
            }
            if let deadline = worker.pendingUntil, now() >= deadline {
                forget(worker)
                throw PairingError.expired
            }
            try await sleep(interval)
        }
    }

    /// Deletes a pending Worker's key and entry.
    private func forget(_ worker: PairedWorker) {
        if let tag = worker.keyTag { try? keyStore.deleteKey(tag: tag) }
        try? store.remove(id: worker.id)
    }

    /// At most 64 UTF-16 code units (what a JavaScript `length` counts), cut at a character.
    static func truncatedName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var out = ""
        for character in trimmed {
            if out.utf16.count + character.utf16.count > 64 { break }
            out.append(character)
        }
        return out.isEmpty ? "Device" : out
    }
}
