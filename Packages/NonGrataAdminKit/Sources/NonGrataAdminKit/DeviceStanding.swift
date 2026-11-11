// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation

/// Where one device stands, from what `lookup` by its support code answers and, when its install
/// ID is known, that ID's row in the ban list.
public enum DeviceStanding: Sendable, Equatable {
    /// Unbanned by support code; it has not checked in since.
    case unbanPending
    /// Its unban took effect on that check, and it has not checked in since.
    case unbanned(at: Date)
    /// Its install ID is on the ban list, and its last check (if any) was not blocked.
    case banned
    case blocked(lastAt: Date)
    case allowed(lastAt: Date)
    /// No checks in the Worker's window, and nothing else says where it stands.
    case noActivity

    public init(lookup: RefLookup, installBan: Ban?) {
        let last = lookup.checks.first
        if let unban = lookup.unban {
            if let consumed = unban.consumedAt {
                // A consumed unban stays on record: once the device checks in after it (banned
                // again, say), that check tells its state.
                if installBan == nil, last.map({ $0.createdAt <= consumed }) ?? true {
                    self = .unbanned(at: consumed)
                    return
                }
            } else if !(installBan.map { $0.reason == .manual && $0.createdAt > unban.createdAt } ?? false) {
                // A manual ban made after the unban was scheduled survives it (the Worker keeps
                // the newer decision), so then the ban is what counts.
                self = .unbanPending
                return
            }
        }
        if installBan != nil, last?.blocked != true {
            self = .banned
        } else if let last {
            self = last.blocked ? .blocked(lastAt: last.createdAt) : .allowed(lastAt: last.createdAt)
        } else {
            self = .noActivity
        }
    }
}
