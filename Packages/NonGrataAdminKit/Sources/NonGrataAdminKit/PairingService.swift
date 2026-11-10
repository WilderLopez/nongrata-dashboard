// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation

public enum PairingError: Error, Equatable, Sendable {
    /// The Worker's verification code is not the one this device computes from its own key.
    /// Someone may have swapped the public key; the key is deleted and the admin should cancel.
    case verificationCodeMismatch
    /// The Worker no longer knows the device: the admin cancelled, or the pairing expired.
    case rejected
    /// Ten minutes passed without approval.
    case expired
}

/// The device side of pairing (DEVICE-PAIRING.md section 2): create the key, claim, show the
/// code, wait for approval.
@MainActor
public final class PairingService {
    /// How long a claimed pairing can wait for approval at most (the pairing's own lifetime).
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
            let worker = PairedWorker(
                url: link.workerURL,
                credential: .device(deviceID: response.deviceID, role: response.role, keyTag: tag),
                addedAt: claimedAt,
                pendingVerificationCode: code,
                pendingUntil: claimedAt.addingTimeInterval(Self.approvalWindow)
            )
            try store.save(worker)
            return worker
        } catch {
            try? keyStore.deleteKey(tag: tag)
            throw error
        }
    }

    /// Polls `GET /v1/admin/me` until the admin approves (returns the device) or the pairing
    /// is gone. Transient errors are retried until `pendingUntil`.
    public func waitForApproval(of worker: PairedWorker, client: AdminClient, every interval: Duration = .seconds(2)) async throws -> PairedWorker {
        while true {
            if let deadline = worker.pendingUntil, now() >= deadline { throw PairingError.expired }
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
                throw PairingError.rejected
            } catch let error as AdminError where error.isRetryable {
                // Keep polling: the phone may be offline for a moment.
            }
            try await sleep(interval)
        }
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
