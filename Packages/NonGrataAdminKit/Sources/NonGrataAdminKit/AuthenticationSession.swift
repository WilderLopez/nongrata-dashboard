// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation

/// When Face ID or Touch ID is asked (DEVICE-PAIRING.md section 7), apart from the Secure
/// Enclave so it can be tested: generic over the authenticated context, an `LAContext` in the app.
///
/// - Reads reuse the last successful authentication while `policy` allows it.
/// - Reads that arrive while one is being asked for wait for that one instead of asking again:
///   a screen that loads several things at once shows one prompt. If it fails or is cancelled,
///   they fail with it.
/// - Mutations and pairing always ask. A successful one also starts the read session, so the
///   lists that reload after a ban do not ask a second time.
@MainActor
final class AuthenticationSession<Context: AnyObject> {
    private let policy: AuthenticationSessionPolicy
    private let now: () -> Date
    private let invalidate: (Context) -> Void
    private var current: (context: Context, authenticatedAt: Date)?
    /// The reads waiting for the read prompt on screen; `nil` when there is none.
    private var waiting: [CheckedContinuation<Void, Never>]?
    /// How many reads wait for the prompt on screen (for tests).
    var waitingReads: Int { waiting?.count ?? 0 }

    init(policy: AuthenticationSessionPolicy, now: @escaping () -> Date,
         invalidate: @escaping (Context) -> Void = { _ in }) {
        self.policy = policy
        self.now = now
        self.invalidate = invalidate
    }

    /// An authenticated context for `use`: the session's, or a new one from `evaluate` (which
    /// shows the prompt and returns `nil` when it fails or is cancelled).
    func context(for use: KeyUse, evaluate: (KeyUse) async -> Context?) async -> Context? {
        if let reusable = reusable(for: use) { return reusable }
        let isRead = !use.requiresFreshAuthentication
        if isRead {
            if waiting != nil {
                await withCheckedContinuation { waiting?.append($0) }
                return reusable(for: use)
            }
            waiting = []
        }
        let context = await evaluate(use)
        if let context { start(context) }
        if isRead {
            let waiters = waiting ?? []
            waiting = nil
            waiters.forEach { $0.resume() }
        }
        return context
    }

    /// Forgets the session: the next read asks again.
    func end() {
        if let current { invalidate(current.context) }
        current = nil
    }

    private func start(_ context: Context) {
        end()
        current = (context, now())
    }

    private func reusable(for use: KeyUse) -> Context? {
        guard let current, policy.mayReuse(authenticatedAt: current.authenticatedAt, now: now(), use: use) else { return nil }
        return current.context
    }
}
