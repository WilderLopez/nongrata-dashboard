// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation

/// What the text typed in Home's one field can be, from its shape alone. A support code and an
/// install ID have a shape; a user ID is whatever the app uses, so it can look like either: where
/// the Worker links users, the screen asks it before it settles on a device.
public enum FindQuery: Sendable, Equatable {
    case empty
    /// Eight hex characters, however they were typed: spaces, dashes and lowercase are forgiven.
    case supportCode(ref: String)
    /// Hex and shorter than an install ID, but not eight characters: a support code with one
    /// more or one less, or a numeric user ID.
    case shortHex(count: Int)
    /// Eight characters that are not all hex: a mistyped support code, or a user ID.
    case eightCharacters
    /// The hash of an install ID, as the ban list and the logs show it.
    case installHash(String)
    /// The shape of an install ID. A user ID may be a UUID too.
    case uuid(String)
    /// Never an install ID or a support code.
    case other(String)

    public init(text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A code read out over the phone comes with spaces or a dash, or a character more or
        // less. Hashed as an install ID it would open another device, under another code. An
        // install ID is a UUID: 32 hex characters at least.
        let compact = value.filter { !$0.isWhitespace && $0 != "-" }
        if value.isEmpty {
            self = .empty
        } else if compact.count < 32, compact.allSatisfy(\.isHexDigit) {
            self = SupportCode.normalize(compact).map { .supportCode(ref: $0) } ?? .shortHex(count: compact.count)
        } else if value.count == 8 {
            self = .eightCharacters
        } else if SupportCode.isHash(value.lowercased()) {
            self = .installHash(value.lowercased())
        } else if UUID(uuidString: value) != nil {
            self = .uuid(value)
        } else {
            self = .other(value)
        }
    }

    /// The text as a user ID: as it was typed, capitals included. `nil` for an install hash,
    /// which is looked up as what it is.
    public func userID(in text: String) -> String? {
        switch self {
        case .empty, .installHash: nil
        case .supportCode, .shortHex, .eightCharacters, .uuid, .other: text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}
