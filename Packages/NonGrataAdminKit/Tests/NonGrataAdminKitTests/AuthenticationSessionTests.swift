// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation
import Testing
@testable import NonGrataAdminKit

@MainActor
@Suite("Authentication session")
struct AuthenticationSessionTests {
    /// Stands in for an `LAContext`.
    final class Context {
        let use: KeyUse
        var isInvalidated = false
        init(use: KeyUse) { self.use = use }
    }

    /// The prompt: counts how often it is shown, and can be held open or cancelled.
    @MainActor
    final class Prompt {
        var shown: [KeyUse] = []
        var gate: Gate?
        var cancels = false

        func evaluate(_ use: KeyUse) async -> Context? {
            shown.append(use)
            if let gate { await gate.wait() }
            return cancels ? nil : Context(use: use)
        }
    }

    final class Clock {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
    }

    private func session(_ clock: Clock) -> AuthenticationSession<Context> {
        AuthenticationSession(policy: .init(), now: { clock.now }) { $0.isInvalidated = true }
    }

    @Test("Reads made together share one prompt")
    func readsTogether() async {
        let clock = Clock()
        let session = session(clock)
        let prompt = Prompt()
        let gate = Gate()
        prompt.gate = gate
        var contexts: [Context?] = []
        for _ in 0..<3 {
            Task { contexts.append(await session.context(for: .read, evaluate: prompt.evaluate)) }
        }
        await settle { session.waitingReads == 2 }
        gate.open()
        await settle { contexts.count == 3 }
        #expect(prompt.shown == [.read])
        #expect(contexts.count == 3)
        #expect(contexts.allSatisfy { $0 != nil && $0 === contexts[0] })
    }

    @Test("A cancelled prompt fails the reads waiting for it, without asking again")
    func cancelled() async {
        let session = session(Clock())
        let prompt = Prompt()
        let gate = Gate()
        prompt.gate = gate
        prompt.cancels = true
        var results: [Bool] = []
        for _ in 0..<2 {
            Task { results.append(await session.context(for: .read, evaluate: prompt.evaluate) != nil) }
        }
        await settle { session.waitingReads == 1 }
        gate.open()
        await settle { results.count == 2 }
        #expect(results == [false, false])
        #expect(prompt.shown == [.read])

        prompt.cancels = false
        #expect(await session.context(for: .read, evaluate: prompt.evaluate) != nil, "the next read asks again")
        #expect(prompt.shown == [.read, .read])
    }

    @Test("Reads reuse the session for 5 minutes; ending it asks again")
    func reuse() async {
        let clock = Clock()
        let session = session(clock)
        let prompt = Prompt()
        let first = await session.context(for: .read, evaluate: prompt.evaluate)
        clock.now += 299
        #expect(await session.context(for: .read, evaluate: prompt.evaluate) === first)
        clock.now += 1
        #expect(await session.context(for: .read, evaluate: prompt.evaluate) !== first)
        #expect(first?.isInvalidated == true)
        session.end()
        _ = await session.context(for: .read, evaluate: prompt.evaluate)
        #expect(prompt.shown == [.read, .read, .read])
    }

    @Test("A ban always asks, and its prompt serves the reads after it", arguments: [KeyUse.mutation, .pairing])
    func mutation(use: KeyUse) async {
        let session = session(Clock())
        let prompt = Prompt()
        let read = await session.context(for: .read, evaluate: prompt.evaluate)
        let fresh = await session.context(for: use, evaluate: prompt.evaluate)
        #expect(fresh !== read && fresh?.use == use)
        #expect(await session.context(for: use, evaluate: prompt.evaluate) !== fresh, "never reused for another")
        let after = await session.context(for: .read, evaluate: prompt.evaluate)
        #expect(after?.use == use)
        #expect(prompt.shown == [.read, use, use])
    }

    @Test("A cancelled ban leaves the read session as it was")
    func cancelledMutation() async {
        let session = session(Clock())
        let prompt = Prompt()
        let read = await session.context(for: .read, evaluate: prompt.evaluate)
        prompt.cancels = true
        #expect(await session.context(for: .mutation, evaluate: prompt.evaluate) == nil)
        prompt.cancels = false
        #expect(await session.context(for: .read, evaluate: prompt.evaluate) === read)
        #expect(read?.isInvalidated == false)
    }
}
