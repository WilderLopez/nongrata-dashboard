// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation
import NonGrataAdminKit
#if canImport(UIKit)
import UIKit
#endif

/// Everything the app needs from the system, built once at launch. Previews and demo mode
/// replace pieces of it with in-memory versions.
@MainActor
struct AppEnvironment {
    var keyStore: any SigningKeyStore
    var workerStore: any PairedWorkerStore
    var transport: any HTTPTransport

    static func live() -> AppEnvironment {
        let service = Bundle.main.bundleIdentifier ?? "nongrata-dashboard"
        return AppEnvironment(
            keyStore: makeKeyStore(service: service),
            workerStore: SecretStoragePairedWorkerStore(storage: KeychainSecretStorage(service: "\(service).workers")),
            transport: URLSessionTransport()
        )
    }

    static func inMemory() -> AppEnvironment {
        AppEnvironment(
            keyStore: UnavailableKeyStore(),
            workerStore: SecretStoragePairedWorkerStore(storage: InMemorySecretStorage()),
            transport: DemoWorker()
        )
    }

    /// Why Face ID or Touch ID is asked for. iOS shows the sentence as it is, under the app's
    /// name. macOS writes its own around it, "NonGrata is trying to <reason>." ("La app NonGrata
    /// está intentando <reason>." in Spanish), so there the reason is only how that sentence ends.
    static var prompts: AuthenticationPrompts {
        #if os(macOS)
        return AuthenticationPrompts(
            read: String(localized: "read your Workers"),
            mutation: String(localized: "change your ban list"),
            pairing: String(localized: "pair this device with the Worker")
        )
        #else
        return AuthenticationPrompts(
            read: String(localized: "Unlock NonGrata to read your Workers."),
            mutation: String(localized: "Confirm this change to your ban list."),
            pairing: String(localized: "Confirm pairing this device with the Worker.")
        )
        #endif
    }

    private static func makeKeyStore(service: String) -> any SigningKeyStore {
        #if targetEnvironment(simulator)
        #if DEBUG
        // DEBUG ONLY: the Simulator has no Secure Enclave, so keys live in software in the
        // Simulator's Keychain. Never in a release build, never on a device.
        return SoftwareKeyStore(storage: KeychainSecretStorage(service: "\(service).simulator-software-keys"))
        #else
        return UnavailableKeyStore()
        #endif
        #else
        // Keeps each key's Face ID / Touch ID enrollment state, to tell a re-enrollment apart.
        return SecureEnclaveKeyStore(prompts: prompts, stateStorage: KeychainSecretStorage(service: "\(service).key-state"))
        #endif
    }
}

/// A key store that cannot do anything: release builds on the Simulator, previews.
@MainActor
final class UnavailableKeyStore: SigningKeyStore {
    func createKey(tag: String) throws(SigningKeyError) -> Data { throw .unavailable }
    func publicKey(tag: String) throws(SigningKeyError) -> Data { throw .unavailable }
    func sign(_ message: Data, tag: String, use: KeyUse) async throws(SigningKeyError) -> Data { throw .unavailable }
    func deleteKey(tag: String) throws(SigningKeyError) {}
    func endSession() {}
}

/// What this device calls itself in the Worker's device list.
@MainActor
enum ThisDevice {
    static var platform: DevicePlatform {
        #if os(macOS)
        .macos
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? .ipados : .ios
        #endif
    }

    static var defaultName: String {
        #if os(macOS)
        Host.current().localizedName ?? "Mac"
        #else
        UIDevice.current.name
        #endif
    }
}
