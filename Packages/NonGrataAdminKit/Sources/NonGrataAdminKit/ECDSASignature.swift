// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation

/// The signature format of DEVICE-PAIRING.md section 3.3: raw `r || s`, 64 bytes, each
/// big-endian and left-padded to 32 bytes. `SecKeyCreateSignature` returns ASN.1 DER
/// (`SEQUENCE { INTEGER r, INTEGER s }`), so the Secure Enclave key store converts it here.
public enum ECDSASignature {
    public static let rawLength = 64
    private static let scalarLength = 32

    public enum Failure: Error, Equatable {
        case malformedDER
        case integerTooLong
        case negativeInteger
        case zeroInteger
    }

    /// DER to raw. Accepts non-minimal leading zeros (still within 32 significant bytes) but
    /// rejects anything else that is not exactly a sequence of two positive integers.
    public static func raw(fromDER der: Data) throws(Failure) -> Data {
        var reader = DERReader(bytes: Array(der))
        guard reader.read() == 0x30, let length = reader.readLength(), length == reader.remaining else {
            throw .malformedDER
        }
        let r = try reader.readPositiveInteger()
        let s = try reader.readPositiveInteger()
        guard reader.remaining == 0 else { throw .malformedDER }
        return Data(leftPad(r) + leftPad(s))
    }

    /// Raw to DER (minimal encoding). The Secure Enclave never needs it; tests and the
    /// software key store use it to exercise the same conversion path.
    public static func der(fromRaw raw: Data) throws(Failure) -> Data {
        guard raw.count == rawLength else { throw .malformedDER }
        let bytes = Array(raw)
        let r = derInteger(Array(bytes[0..<scalarLength]))
        let s = derInteger(Array(bytes[scalarLength...]))
        let body = r + s
        return Data([0x30, UInt8(body.count)] + body)
    }

    private static func leftPad(_ magnitude: [UInt8]) -> [UInt8] {
        [UInt8](repeating: 0, count: scalarLength - magnitude.count) + magnitude
    }

    private static func derInteger(_ scalar: [UInt8]) -> [UInt8] {
        var magnitude = Array(scalar.drop { $0 == 0 })
        if magnitude.isEmpty { magnitude = [0] }
        if magnitude[0] & 0x80 != 0 { magnitude.insert(0, at: 0) }
        return [0x02, UInt8(magnitude.count)] + magnitude
    }

    private struct DERReader {
        let bytes: [UInt8]
        var offset = 0

        var remaining: Int { bytes.count - offset }

        mutating func read() -> UInt8? {
            guard offset < bytes.count else { return nil }
            defer { offset += 1 }
            return bytes[offset]
        }

        /// Short form, or long form with one length byte (a P-256 signature is at most 72 bytes).
        mutating func readLength() -> Int? {
            guard let first = read() else { return nil }
            if first < 0x80 { return Int(first) }
            guard first == 0x81, let next = read() else { return nil }
            return Int(next)
        }

        mutating func readPositiveInteger() throws(Failure) -> [UInt8] {
            guard read() == 0x02, let length = readLength(), length > 0, length <= remaining else {
                throw .malformedDER
            }
            let value = Array(bytes[offset..<offset + length])
            offset += length
            if value[0] & 0x80 != 0 { throw .negativeInteger }
            let magnitude = Array(value.drop { $0 == 0 })
            if magnitude.isEmpty { throw .zeroInteger }
            if magnitude.count > scalarLength { throw .integerTooLong }
            return magnitude
        }
    }
}
