// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation

/// What a typed or pasted identifier is sent as. A hash sent as a value is hashed again by the
/// Worker: the ban is stored and never matches, and nothing says so. So the shape of the text
/// decides: there is no switch to get wrong.
public enum IdentifierEntry: Sendable, Equatable {
    case empty
    /// Sent as the raw value: the Worker hashes it.
    case value(String)
    /// Sent as the hash, lowercased.
    case hash(String)
    /// A support code where a value was expected. It is neither a value nor a hash.
    case supportCode
    /// 64 hex characters as a user ID. An app may use such IDs, so the person has to say which
    /// it is: `hash` is the text as a hash, `value` as it was typed.
    case hashOrUserID(hash: String, value: String)

    /// The values of `idfv`, `install`, `icloud` and `android_id` never have the shape of a hash
    /// or of a support code; a `user` ID is whatever the app uses.
    public init(kind: IdentifierKind, text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty {
            self = .empty
        } else {
            switch SupportCode.shape(of: value) {
            case .hash: self = kind == .user ? .hashOrUserID(hash: value.lowercased(), value: value) : .hash(value.lowercased())
            case .supportCode: self = kind == .user ? .value(value) : .supportCode
            case .other: self = .value(value)
            }
        }
    }

    /// What to send, when there is no doubt.
    public var input: IdentifierInput? {
        switch self {
        case .value(let value): .value(value)
        case .hash(let hash): .hash(hash)
        case .empty, .supportCode, .hashOrUserID: nil
        }
    }

    /// The person has to choose between a hash and a user ID before anything is sent.
    public var needsChoice: Bool {
        if case .hashOrUserID = self { return true }
        return false
    }
}
