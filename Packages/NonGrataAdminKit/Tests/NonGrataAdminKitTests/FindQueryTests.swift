// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation
import Testing
@testable import NonGrataAdminKit

@Suite("Find query")
struct FindQueryTests {
    @Test("The shape of what was typed", arguments: [
        ("", FindQuery.empty),
        ("  \n", .empty),
        ("7f3a9c21", .supportCode(ref: "7F3A9C21")),
        (" 7F3A-9C21 ", .supportCode(ref: "7F3A9C21")),
        ("7F3A 9C2", .shortHex(count: 7)),
        ("48213", .shortHex(count: 5)),
        ("7F3A9C2G", .eightCharacters),
        ("u-123456", .eightCharacters),
        (String(repeating: "AB", count: 32), .installHash(String(repeating: "ab", count: 32))),
        ("3F2504E0-4F89-11D3-9A0C-0305E82C3301", .uuid("3F2504E0-4F89-11D3-9A0C-0305E82C3301")),
        (" 0193a5b2-7c1e-7d3a-9f00-1b2c3d4e5f60 ", .uuid("0193a5b2-7c1e-7d3a-9f00-1b2c3d4e5f60")),
        ("user-42", .other("user-42")),
        ("Ana.Perez@example.com", .other("Ana.Perez@example.com")),
    ])
    func shape(text: String, expected: FindQuery) {
        #expect(FindQuery(text: text) == expected)
    }

    @Test("As a user ID the text goes as it was typed; an install hash is never one")
    func userID() {
        #expect(FindQuery(text: " 7f3a-9c21 ").userID(in: " 7f3a-9c21 ") == "7f3a-9c21")
        #expect(FindQuery(text: "Ana42").userID(in: "Ana42") == "Ana42")
        let hash = String(repeating: "ab", count: 32)
        #expect(FindQuery(text: hash).userID(in: hash) == nil)
        #expect(FindQuery(text: " ").userID(in: " ") == nil)
    }
}
