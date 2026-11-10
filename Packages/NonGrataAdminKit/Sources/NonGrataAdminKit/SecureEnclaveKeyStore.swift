// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation
import LocalAuthentication
import Security

/// The real key store: one permanent P-256 key per Worker in the Secure Enclave
/// (DEVICE-PAIRING.md section 7).
///
/// - The key is created with `.privateKeyUsage` plus `.biometryCurrentSet` (`.userPresence`
///   where there is no biometry), accessible only when unlocked, on this device only.
/// - Reads reuse one authenticated `LAContext` for at most `policy.maxAge` (5 minutes).
///   Mutations and the pairing proof evaluate a new context, so Face ID or Touch ID is asked
///   every time.
///
/// Not covered by `swift test`: it needs a Secure Enclave and a signed app. The pieces it relies
/// on (DER conversion, reuse policy) are tested on their own.
@MainActor
public final class SecureEnclaveKeyStore: SigningKeyStore {
    private let prompts: AuthenticationPrompts
    private let policy: AuthenticationSessionPolicy
    private let now: () -> Date
    private var session: (context: LAContext, authenticatedAt: Date)?

    public init(prompts: AuthenticationPrompts, policy: AuthenticationSessionPolicy = .init(), now: @escaping () -> Date = Date.init) {
        self.prompts = prompts
        self.policy = policy
        self.now = now
    }

    /// Whether this device has a Secure Enclave at all.
    public static var isAvailable: Bool {
        #if targetEnvironment(simulator)
        false
        #else
        // Creating a throwaway, non-permanent key is the only reliable test on every platform.
        var error: Unmanaged<CFError>?
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
            kSecPrivateKeyAttrs as String: [kSecAttrIsPermanent as String: false],
        ]
        return SecKeyCreateRandomKey(attributes as CFDictionary, &error) != nil
        #endif
    }

    private static var hasBiometry: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    public func createKey(tag: String) throws(SigningKeyError) -> Data {
        if (try? privateKey(tag: tag, context: nil)) != nil { throw .system("a key with this tag exists") }
        let flags: SecAccessControlCreateFlags = Self.hasBiometry
            ? [.privateKeyUsage, .biometryCurrentSet]
            : [.privateKeyUsage, .userPresence]
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            kCFAllocatorDefault, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, flags, &error
        ) else {
            throw .system(Self.describe(error))
        }
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
            kSecUseDataProtectionKeychain as String: true,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: Data(tag.utf8),
                kSecAttrAccessControl as String: access,
            ] as [String: Any],
        ]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw Self.isMissingEnclave(error) ? .unavailable : .system(Self.describe(error))
        }
        return try Self.publicKeyData(of: key)
    }

    public func publicKey(tag: String) throws(SigningKeyError) -> Data {
        try Self.publicKeyData(of: privateKey(tag: tag, context: nil))
    }

    public func sign(_ message: Data, tag: String, use: KeyUse) async throws(SigningKeyError) -> Data {
        let context = try await authenticatedContext(for: use)
        let key = try privateKey(tag: tag, context: context)
        var error: Unmanaged<CFError>?
        guard let der = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, message as CFData, &error) as Data? else {
            if Self.isAuthenticationFailure(error) {
                endSession()
                throw .authenticationFailed
            }
            throw .system(Self.describe(error))
        }
        do {
            return try ECDSASignature.raw(fromDER: der)
        } catch {
            throw .system("unexpected signature encoding")
        }
    }

    public func deleteKey(tag: String) throws(SigningKeyError) {
        let status = SecItemDelete(Self.keyQuery(tag: tag) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw .system("SecItemDelete \(status)")
        }
    }

    public func endSession() {
        session?.context.invalidate()
        session = nil
    }

    // MARK: - Private

    private func authenticatedContext(for use: KeyUse) async throws(SigningKeyError) -> LAContext {
        if let session, policy.mayReuse(authenticatedAt: session.authenticatedAt, now: now(), use: use) {
            return session.context
        }
        let context = LAContext()
        if !use.requiresFreshAuthentication {
            // A device unlock with biometry in the last few minutes counts for reads only.
            context.touchIDAuthenticationAllowableReuseDuration = min(policy.maxAge, LATouchIDAuthenticationMaximumAllowableReuseDuration)
        }
        let laPolicy: LAPolicy = Self.hasBiometry ? .deviceOwnerAuthenticationWithBiometrics : .deviceOwnerAuthentication
        let reason = prompts.reason(for: use)
        let ok: Bool = await withCheckedContinuation { continuation in
            context.evaluatePolicy(laPolicy, localizedReason: reason) { success, _ in
                continuation.resume(returning: success)
            }
        }
        guard ok else { throw .authenticationFailed }
        if !use.requiresFreshAuthentication {
            endSession()
            session = (context, now())
        }
        return context
    }

    private func privateKey(tag: String, context: LAContext?) throws(SigningKeyError) -> SecKey {
        var query = Self.keyQuery(tag: tag)
        query[kSecReturnRef as String] = true
        if let context { query[kSecUseAuthenticationContext as String] = context }
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let item, CFGetTypeID(item) == SecKeyGetTypeID() else {
            throw status == errSecItemNotFound ? .keyNotFound : .system("SecItemCopyMatching \(status)")
        }
        return item as! SecKey // swiftlint:disable:this force_cast (type checked above)
    }

    private static func keyQuery(tag: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassKey,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecAttrApplicationTag as String: Data(tag.utf8),
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    private static func publicKeyData(of privateKey: SecKey) throws(SigningKeyError) -> Data {
        var error: Unmanaged<CFError>?
        guard let publicKey = SecKeyCopyPublicKey(privateKey),
              let data = SecKeyCopyExternalRepresentation(publicKey, &error) as Data?,
              data.count == 65, data.first == 0x04 else {
            throw .system(describe(error))
        }
        return data
    }

    private static func describe(_ error: Unmanaged<CFError>?) -> String {
        guard let error = error?.takeRetainedValue() else { return "unknown error" }
        return CFErrorCopyDescription(error) as String? ?? "unknown error"
    }

    private static func code(_ error: Unmanaged<CFError>?) -> Int? {
        error.map { CFErrorGetCode($0.takeUnretainedValue()) }
    }

    private static func isAuthenticationFailure(_ error: Unmanaged<CFError>?) -> Bool {
        guard let code = code(error) else { return false }
        return code == Int(errSecUserCanceled) || code == Int(errSecAuthFailed)
            || code == LAError.userCancel.rawValue || code == LAError.authenticationFailed.rawValue
            || code == LAError.systemCancel.rawValue || code == LAError.appCancel.rawValue
    }

    private static func isMissingEnclave(_ error: Unmanaged<CFError>?) -> Bool {
        code(error) == Int(errSecUnimplemented) || code(error) == Int(errSecNotAvailable)
    }
}
