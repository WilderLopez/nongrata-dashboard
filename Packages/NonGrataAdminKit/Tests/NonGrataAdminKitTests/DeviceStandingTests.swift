// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation
import Testing
@testable import NonGrataAdminKit

@Suite("Device standing")
struct DeviceStandingTests {
    private func date(_ ms: Int64) -> Date { Date(milliseconds: ms) }

    private func check(_ ms: Int64, blocked: Bool) -> Check {
        Check(ref: nil, blocked: blocked, matched: blocked, bit0: nil, intent: "launch", createdAt: date(ms))
    }

    private func lookup(unban: RefLookup.Unban? = nil, _ checks: Check...) -> RefLookup {
        RefLookup(app: "myapp", ref: "7F3A9C21", unban: unban, checks: checks)
    }

    private func ban(_ ms: Int64, _ reason: BanReason = .manual) -> Ban {
        Ban(hash: String(repeating: "7f3a9c21", count: 8), kind: .install, reason: reason, note: nil, createdAt: date(ms))
    }

    @Test("Without an unban, the last check tells; an install ban counts until it blocks")
    func byChecks() {
        #expect(DeviceStanding(lookup: lookup(), installBan: nil) == .noActivity)
        #expect(DeviceStanding(lookup: lookup(check(900, blocked: true), check(100, blocked: false)), installBan: nil) == .blocked(lastAt: date(900)))
        #expect(DeviceStanding(lookup: lookup(check(900, blocked: false)), installBan: nil) == .allowed(lastAt: date(900)))
        #expect(DeviceStanding(lookup: lookup(check(900, blocked: false)), installBan: ban(950)) == .banned)
        #expect(DeviceStanding(lookup: lookup(), installBan: ban(950)) == .banned)
        #expect(DeviceStanding(lookup: lookup(check(990, blocked: true)), installBan: ban(950)) == .blocked(lastAt: date(990)))
    }

    @Test("A pending unban waits for the next check, whatever older bans say")
    func pending() {
        let pending = RefLookup.Unban(createdAt: date(500), consumedAt: nil)
        #expect(DeviceStanding(lookup: lookup(unban: pending, check(400, blocked: true)), installBan: nil) == .unbanPending)
        #expect(DeviceStanding(lookup: lookup(unban: pending, check(400, blocked: true)), installBan: ban(300)) == .unbanPending,
                "an older manual ban goes on that check")
        #expect(DeviceStanding(lookup: lookup(unban: pending, check(400, blocked: true)), installBan: ban(600, .propagated)) == .unbanPending,
                "an automatic one too")
    }

    @Test("A manual ban made after the unban was scheduled survives it, so it counts")
    func bannedAfterUnban() {
        let pending = RefLookup.Unban(createdAt: date(500), consumedAt: nil)
        #expect(DeviceStanding(lookup: lookup(unban: pending, check(400, blocked: true)), installBan: ban(600)) == .blocked(lastAt: date(400)))
        #expect(DeviceStanding(lookup: lookup(unban: pending, check(400, blocked: false)), installBan: ban(600)) == .banned)
    }

    @Test("A consumed unban holds until a later check or ban")
    func consumed() {
        let consumed = RefLookup.Unban(createdAt: date(500), consumedAt: date(700))
        // The Worker logs the check that consumes an unban with the same time.
        #expect(DeviceStanding(lookup: lookup(unban: consumed, check(700, blocked: false), check(400, blocked: true)), installBan: nil) == .unbanned(at: date(700)))
        #expect(DeviceStanding(lookup: lookup(unban: consumed), installBan: nil) == .unbanned(at: date(700)))
        #expect(DeviceStanding(lookup: lookup(unban: consumed, check(800, blocked: false)), installBan: nil) == .allowed(lastAt: date(800)))
        #expect(DeviceStanding(lookup: lookup(unban: consumed, check(800, blocked: true)), installBan: nil) == .blocked(lastAt: date(800)))
        #expect(DeviceStanding(lookup: lookup(unban: consumed, check(700, blocked: false)), installBan: ban(750)) == .banned)
    }
}
