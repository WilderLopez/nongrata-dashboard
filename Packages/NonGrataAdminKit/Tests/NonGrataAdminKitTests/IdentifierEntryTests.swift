// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation
import Testing
@testable import NonGrataAdminKit

@Suite("Identifier entry")
struct IdentifierEntryTests {
    private let hash = "aa11deb2" + String(repeating: "0f", count: 28)

    private func entry(_ kind: IdentifierKind, _ text: String, byHash: Bool = false) -> IdentifierEntry {
        IdentifierEntry(kind: kind, text: text, byHash: byHash)
    }

    @Test("A value is sent as a value, trimmed")
    func values() {
        #expect(entry(.install, " 5F3A9C21-0000-4000-8000-000000000001\n") == .value("5F3A9C21-0000-4000-8000-000000000001"))
        #expect(entry(.icloud, "_0123456789abcdef0123456789abcdef").input == .value("_0123456789abcdef0123456789abcdef"))
        #expect(entry(.user, "user-42").input == .value("user-42"))
        #expect(entry(.install, "  ") == .empty)
        #expect(entry(.install, "  ").input == nil)
    }

    @Test("A pasted hash is never sent as a value: the Worker would hash it again",
          arguments: [IdentifierKind.idfv, .install, .icloud, .androidID])
    func pastedHash(kind: IdentifierKind) {
        #expect(entry(kind, hash) == .hash(hash))
        #expect(entry(kind, " \(hash.uppercased()) ").input == .hash(hash))
        #expect(entry(kind, hash, byHash: true).input == .hash(hash))
    }

    @Test("A user ID with the shape of a hash is asked about, never guessed")
    func userIDLikeAHash() {
        let typed = hash.uppercased()
        #expect(entry(.user, typed) == .hashOrUserID(hash: hash, value: typed))
        #expect(entry(.user, typed).input == nil)
        #expect(entry(.user, typed).needsChoice)
        #expect(entry(.user, typed, byHash: true) == .hash(hash))
        #expect(!entry(.icloud, hash).needsChoice)
    }

    @Test("A support code is not a value, except as a user ID")
    func supportCode() {
        #expect(entry(.install, "86e23efe") == .supportCode)
        #expect(entry(.icloud, "86E23EFE").input == nil)
        #expect(entry(.user, "86E23EFE") == .value("86E23EFE"))
    }

    @Test("With the switch on, only a hash goes out")
    func switchOn() {
        #expect(entry(.install, "86E23EFE", byHash: true) == .notAHash)
        #expect(entry(.user, "user-42", byHash: true).input == nil)
    }
}
