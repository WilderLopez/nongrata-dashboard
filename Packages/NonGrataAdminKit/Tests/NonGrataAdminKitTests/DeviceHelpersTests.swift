// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation
import Testing
@testable import NonGrataAdminKit

@Suite("Device helpers")
struct DeviceHelpersTests {
    let installHash = "86e23efe0c1d2e3f405162738495a6b7c8d9e0f1a2b3c4d5e6f708192a3b4c5d"

    @Test("The support code of an install hash is its first 8 characters, uppercased")
    func refFromInstallHash() {
        #expect(SupportCode.ref(installHash: installHash) == "86E23EFE")
        #expect(SupportCode.ref(installHash: "86E23EFE") == nil)
        #expect(SupportCode.ref(installHash: installHash.uppercased()) == nil)
    }

    @Test("Shape tells a support code and a hash from a value")
    func shape() {
        #expect(SupportCode.shape(of: " 86e23efe ") == .supportCode)
        #expect(SupportCode.shape(of: installHash.uppercased()) == .hash)
        #expect(SupportCode.shape(of: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F") == .other)
        #expect(SupportCode.shape(of: "86E23EF") == .other)
    }

    @Test("Unbanning an install hash also unbans its device by support code")
    func unbanInstallHash() throws {
        let request = UnbanRequest.identifier(app: "myapp", kind: .install, .hash(installHash))
        #expect(request.ref == "86E23EFE")
        let json = try String(decoding: JSONEncoder().encode(request), as: UTF8.self)
        #expect(json.contains(#""ref":"86E23EFE""#))
        #expect(json.contains(#""hash":"\#(installHash)""#))
    }

    @Test("Other identifiers, and an install value, are unbanned alone", arguments: [
        (IdentifierKind.idfv, IdentifierInput.hash("86e23efe0c1d2e3f405162738495a6b7c8d9e0f1a2b3c4d5e6f708192a3b4c5d")),
        (.user, .hash("86e23efe0c1d2e3f405162738495a6b7c8d9e0f1a2b3c4d5e6f708192a3b4c5d")),
        (.install, .value("E621E1F8-C36C-495A-93FC-0C247A3E6E5F")),
    ])
    func unbanOthers(kind: IdentifierKind, identifier: IdentifierInput) {
        #expect(UnbanRequest.identifier(app: "myapp", kind: kind, identifier).ref == nil)
    }

    @Test("Checks are grouped by device, newest device first, with their count")
    func grouping() {
        func check(_ ref: String?, _ ms: Int64) -> Check {
            Check(ref: ref, blocked: true, matched: true, bit0: true, intent: "launch",
                  createdAt: Date(milliseconds: ms))
        }
        let groups = [check("AAAAAAAA", 5), check("BBBBBBBB", 4), check("AAAAAAAA", 3),
                      check(nil, 2), check(nil, 1)].groupedByDevice()
        #expect(groups.map(\.latest.ref) == ["AAAAAAAA", "BBBBBBBB", nil, nil])
        #expect(groups.map(\.count) == [2, 1, 1, 1])
        #expect(groups[0].latest.createdAt == Date(milliseconds: 5))
    }
}
