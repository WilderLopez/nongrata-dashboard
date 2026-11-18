// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation

/// Whether a ban has reached its device. A device learns of a ban on its next check and the
/// Worker sends it nothing, so the only proof is a blocked check made since the ban. In
/// observation mode that check was let in: the words change, not the state.
public enum BanDelivery: Sendable, Equatable {
    /// The device was blocked on a check since the ban, at that time: the first one when the
    /// Worker's automatic bans tell it, else the oldest one found.
    case applied(at: Date)
    /// The device has not been blocked since the ban, and the checks read cover all that time.
    case pending
    /// The ban is older than the checks the Worker keeps, or there were too many to read.
    case unknown
    /// The ban names no device: any device may carry that identifier.
    case noDevice
}

extension BanGroup {
    /// The oldest of the row's bans.
    public var bannedSince: Date { bans.map(\.createdAt).min() ?? newest.createdAt }

    /// What the bans alone tell, or `nil` when only the device's checks can. An automatic ban is
    /// born on a blocked check, so a row that has one is applied.
    public var settledDelivery: BanDelivery? {
        if let first = bans.lazy.filter({ $0.reason == .propagated }).map(\.createdAt).min() {
            return .applied(at: first)
        }
        return ref == nil ? .noDevice : nil
    }
}

extension Array where Element == BanGroup {
    /// The delivery of each row, by its `id`.
    /// - Parameters:
    ///   - blocked: Blocked checks, of any device.
    ///   - coveredSince: `blocked` has every blocked check made from this date on.
    public func deliveries(blocked: [Check], coveredSince: Date) -> [String: BanDelivery] {
        var result: [String: BanDelivery] = [:]
        for group in self {
            if let settled = group.settledDelivery {
                result[group.id] = settled
                continue
            }
            let since = group.bannedSince
            let first = blocked.lazy
                .filter { $0.blocked && $0.ref == group.ref && $0.createdAt >= since }
                .map(\.createdAt)
                .min()
            if let first {
                result[group.id] = .applied(at: first)
            } else {
                result[group.id] = since >= coveredSince ? .pending : .unknown
            }
        }
        return result
    }
}

extension AdminClient {
    /// The delivery of each row of the banned list, by its `id`. Rows the bans do not settle
    /// cost one request for all of them: the blocked checks since the oldest of those bans, and
    /// up to `maxPages` pages when there are many. Bans older than `retention` (how long the
    /// Worker keeps its checks) are `unknown` unless a blocked check says otherwise.
    public func banDeliveries(app: String, groups: [BanGroup], now: Date = Date(),
                              retention: TimeInterval = 30 * 86_400, maxPages: Int = 3) async throws -> [String: BanDelivery] {
        let open = groups.filter { $0.settledDelivery == nil }
        guard let oldest = open.map(\.bannedSince).min() else {
            return groups.deliveries(blocked: [], coveredSince: now)
        }
        let since = Swift.max(oldest, now.addingTimeInterval(-retention))
        var checks: [Check] = []
        var cursor: String?
        var isComplete = false
        for _ in 0..<Swift.max(maxPages, 1) {
            let page = try await self.checks(app: app, blocked: true, since: since, limit: 100, cursor: cursor)
            checks += page.items
            cursor = page.nextCursor
            if cursor == nil {
                isComplete = true
                break
            }
        }
        // Newest first: a list cut short still has every check down to its last one.
        let covered = isComplete ? since : (checks.last?.createdAt ?? now)
        return groups.deliveries(blocked: checks, coveredSince: covered)
    }
}
