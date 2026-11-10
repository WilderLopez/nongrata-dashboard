// Copyright (c) 2026 Wilder Lopez. MIT License.

import CryptoKit
import Foundation
import Testing
@testable import NonGrataAdminKit

@Suite("DER to raw r||s")
struct DERConversionTests {
    private func der(r: [UInt8], s: [UInt8]) -> Data {
        let body = [0x02, UInt8(r.count)] + r + [0x02, UInt8(s.count)] + s
        return Data([0x30, UInt8(body.count)] + body)
    }

    @Test("One-byte integers are left-padded to 32 bytes")
    func tinyIntegers() throws {
        let raw = try ECDSASignature.raw(fromDER: der(r: [0x01], s: [0x7f]))
        #expect(raw == Data(repeating: 0, count: 31) + [0x01] + Data(repeating: 0, count: 31) + [0x7f])
    }

    @Test("The sign byte of a high-bit integer is dropped")
    func signByte() throws {
        let r = [0x00] + [UInt8](repeating: 0xff, count: 32)
        let s = [0x00, 0x80] + [UInt8](repeating: 0x01, count: 31)
        let raw = try ECDSASignature.raw(fromDER: der(r: r, s: s))
        #expect(raw == Data(repeating: 0xff, count: 32) + [0x80] + Data(repeating: 0x01, count: 31))
    }

    @Test("Non-minimal leading zeros are tolerated while the value fits")
    func extraZeros() throws {
        let raw = try ECDSASignature.raw(fromDER: der(r: [0x00, 0x00, 0x05], s: [0x06]))
        #expect(raw.prefix(32) == Data(repeating: 0, count: 31) + [0x05])
    }

    @Test("Long-form sequence length (0x81) is accepted")
    func longFormLength() throws {
        let r = [0x00] + [UInt8](repeating: 0x90, count: 32)
        let s = [0x00] + [UInt8](repeating: 0x91, count: 32)
        let body = [0x02, 33] + r + [0x02, 33] + s
        let raw = try ECDSASignature.raw(fromDER: Data([0x30, 0x81, UInt8(body.count)] + body))
        #expect(raw == Data(repeating: 0x90, count: 32) + Data(repeating: 0x91, count: 32))
    }

    @Test("Malformed input is rejected", arguments: [
        ("not a sequence", "3106020101020101"),
        ("length too long", "3007020101020101"),
        ("length too short", "3005020101020101"),
        ("trailing bytes", "300602010102010100"),
        ("only one integer", "3003020101"),
        ("integer tag wrong", "3006030101020101"),
        ("empty integer", "30050200020101"),
        ("integer past the end", "3006020501020101"),
        ("empty", ""),
    ])
    func malformed(name: String, hex: String) {
        #expect(throws: ECDSASignature.Failure.malformedDER) { try ECDSASignature.raw(fromDER: Data(hex: hex)) }
    }

    @Test("Negative, zero and 33-significant-byte integers are rejected")
    func badIntegers() {
        #expect(throws: ECDSASignature.Failure.negativeInteger) {
            try ECDSASignature.raw(fromDER: der(r: [0x80], s: [0x01]))
        }
        #expect(throws: ECDSASignature.Failure.zeroInteger) {
            try ECDSASignature.raw(fromDER: der(r: [0x00], s: [0x01]))
        }
        #expect(throws: ECDSASignature.Failure.integerTooLong) {
            try ECDSASignature.raw(fromDER: der(r: [0x01] + [UInt8](repeating: 0, count: 32), s: [0x01]))
        }
    }

    @Test("Round trip through CryptoKit's own DER, many times")
    func cryptoKitRoundTrip() throws {
        let key = P256.Signing.PrivateKey()
        let message = Data("round trip".utf8)
        for _ in 0..<200 {
            let signature = try key.signature(for: message)
            let raw = try ECDSASignature.raw(fromDER: signature.derRepresentation)
            #expect(raw == signature.rawRepresentation)
            #expect(try ECDSASignature.der(fromRaw: raw) == signature.derRepresentation)
        }
    }
}

@Suite("Base64url")
struct Base64URLTests {
    @Test("Encodes without padding and with the URL alphabet")
    func encode() {
        #expect(Base64URL.encode(Data([0xfb, 0xff])) == "-_8")
        #expect(Base64URL.encode(Data()) == "")
    }

    @Test("Rejects padding, the standard alphabet, whitespace and non-canonical forms",
          arguments: ["-_8=", "+/8", " -_8", "-_9", "A", "AB==", "ab\n"])
    func strict(input: String) {
        #expect(Base64URL.decode(input) == nil)
    }
}

@MainActor
@Suite("Software key store")
struct SoftwareKeyStoreTests {
    @Test("Signs with raw r||s that CryptoKit verifies")
    func roundTrip() async throws {
        let store = SoftwareKeyStore()
        let publicKey = try store.createKey(tag: "t")
        #expect(publicKey.count == 65 && publicKey.first == 0x04)
        let message = Data("hello".utf8)
        let raw = try await store.sign(message, tag: "t", use: .read)
        #expect(raw.count == 64)
        let verifier = try P256.Signing.PublicKey(x963Representation: publicKey)
        #expect(verifier.isValidSignature(try .init(rawRepresentation: raw), for: message))
        #expect(!verifier.isValidSignature(try .init(rawRepresentation: raw), for: Data("other".utf8)))
    }

    @Test("Refuses to overwrite a key, and fails once deleted")
    func lifecycle() async throws {
        let store = SoftwareKeyStore()
        _ = try store.createKey(tag: "t")
        #expect(throws: SigningKeyError.self) { try store.createKey(tag: "t") }
        try store.deleteKey(tag: "t")
        try store.deleteKey(tag: "t") // deleting twice is fine
        await #expect(throws: SigningKeyError.keyNotFound) { try await store.sign(Data(), tag: "t", use: .read) }
    }
}

@Suite("Authentication reuse")
struct AuthenticationSessionPolicyTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Reads reuse an authentication for under 5 minutes")
    func reads() {
        let policy = AuthenticationSessionPolicy()
        #expect(policy.mayReuse(authenticatedAt: start, now: start.addingTimeInterval(299), use: .read))
        #expect(!policy.mayReuse(authenticatedAt: start, now: start.addingTimeInterval(300), use: .read))
        #expect(!policy.mayReuse(authenticatedAt: nil, now: start, use: .read))
        // A clock that went backwards does not extend the session.
        #expect(!policy.mayReuse(authenticatedAt: start, now: start.addingTimeInterval(-1), use: .read))
    }

    @Test("Mutations and pairing never reuse one", arguments: [KeyUse.mutation, .pairing])
    func fresh(use: KeyUse) {
        #expect(!AuthenticationSessionPolicy().mayReuse(authenticatedAt: start, now: start, use: use))
    }
}

@Suite("Biometry enrollment")
struct BiometryEnrollmentTests {
    @Test("Only a known, different enrollment invalidates the key")
    func changes() {
        let a = Data([1, 2, 3]), b = Data([4, 5, 6])
        #expect(BiometryEnrollment.hasChanged(stored: a, current: b))
        #expect(!BiometryEnrollment.hasChanged(stored: a, current: a))
        #expect(!BiometryEnrollment.hasChanged(stored: nil, current: b))   // key made without biometry
        #expect(!BiometryEnrollment.hasChanged(stored: a, current: nil))   // biometry off now: the OS decides
    }
}
