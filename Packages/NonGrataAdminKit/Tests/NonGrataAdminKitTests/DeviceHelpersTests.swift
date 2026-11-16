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

    private func ban(_ kind: IdentifierKind, _ name: String, ref: String?, _ ms: Int64, reason: BanReason = .propagated,
                     note: String? = nil) -> Ban {
        Ban(hash: Digest.sha256Hex(Data(name.utf8)), kind: kind, reason: reason, note: note,
            createdAt: Date(milliseconds: ms), ref: ref)
    }

    @Test("Bans are grouped by device, newest device first; a ban without a support code stays alone")
    func banGrouping() {
        let install = Ban(hash: installHash, kind: .install, reason: .manual, note: "spam",
                          createdAt: Date(milliseconds: 3), ref: "86E23EFE")
        let groups = [ban(.icloud, "a", ref: "86E23EFE", 7), ban(.user, "b", ref: nil, 6, reason: .manual, note: ""),
                      ban(.idfv, "c", ref: "F8B76CD0", 5), ban(.idfv, "d", ref: "86E23EFE", 4), install,
                      ban(.icloud, "e", ref: nil, 2)].groupedByDevice()
        #expect(groups.map(\.ref) == ["86E23EFE", nil, "F8B76CD0", nil])
        #expect(groups.map(\.bans.count) == [3, 1, 1, 1])
        #expect(Set(groups.map(\.id)).count == 4)
        #expect(groups[0].newest.createdAt == Date(milliseconds: 7))
        #expect(groups[0].kinds == [.idfv, .install, .icloud])
        #expect(groups[0].note == "spam" && groups[1].note == nil)
        #expect(groups.map(\.isAutomatic) == [false, false, true, true])
        #expect(groups.map(\.isDevice) == [true, false, true, false])
    }

    @Test("Unbanning a row: a device by its support code, with its install hash when it is there; a lone ban by its hash")
    func banGroupUnban() throws {
        let install = Ban(hash: installHash, kind: .install, reason: .propagated, note: nil,
                          createdAt: Date(milliseconds: 1), ref: "86E23EFE")
        let whole = [ban(.idfv, "a", ref: "86E23EFE", 2), install].groupedByDevice()[0].unbanRequest(app: "myapp")
        #expect(whole == UnbanRequest(app: "myapp", ref: "86E23EFE", kind: .install, identifier: .hash(installHash)))

        let partial = [ban(.icloud, "a", ref: "86E23EFE", 2)].groupedByDevice()[0].unbanRequest(app: "myapp")
        #expect(partial == UnbanRequest(app: "myapp", ref: "86E23EFE"))
        #expect(try String(decoding: JSONEncoder().encode(partial), as: UTF8.self).contains("hash") == false)

        let alone = ban(.icloud, "a", ref: nil, 2)
        #expect([alone].groupedByDevice()[0].unbanRequest(app: "myapp")
            == UnbanRequest(app: "myapp", kind: .icloud, identifier: .hash(alone.hash)))
    }

    @Test("A ban's support code: the Worker's, or the start of an install hash when it sends none")
    func banRef() throws {
        func decode(_ kind: String, ref: String) throws -> Ban {
            let json = #"{"hash":"\#(installHash)","kind":"\#(kind)","reason":"propagated","note":null,"created_at":5\#(ref)}"#
            return try JSONDecoder().decode(Ban.self, from: Data(json.utf8))
        }
        #expect(try decode("idfv", ref: #","ref":"F8B76CD0""#).ref == "F8B76CD0")
        #expect(try decode("icloud", ref: #","ref":null"#).ref == nil)
        #expect(try decode("icloud", ref: "").ref == nil, "a Worker from before the field")
        #expect(try decode("install", ref: "").ref == "86E23EFE")
        #expect(try decode("install", ref: #","ref":"86E23EFE""#).ref == "86E23EFE")
        let again = try JSONDecoder().decode(Ban.self, from: JSONEncoder().encode(try decode("idfv", ref: #","ref":"F8B76CD0""#)))
        #expect(again.ref == "F8B76CD0")
    }
}
