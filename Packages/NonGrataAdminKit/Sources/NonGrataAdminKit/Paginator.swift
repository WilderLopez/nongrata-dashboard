// Copyright (c) 2026 Wilder Lopez. MIT License.

import Foundation
import Observation

/// Keyset pagination over one listing (`bans`, `checks`, `log`), for infinite scroll.
///
/// The cursor is opaque and only valid for the same listing and filters, so a change of filter
/// means a new `Paginator` (or `reload()` with a new fetch). A page that arrives after a reload
/// is dropped.
@MainActor
@Observable
public final class Paginator<Item: Sendable & Decodable & Identifiable> {
    public typealias Fetch = @MainActor (_ cursor: String?) async throws -> Page<Item>

    public private(set) var items: [Item] = []
    public private(set) var isLoading = false
    /// `false` once a page came with `next_cursor: null`.
    public private(set) var hasMore = true
    public private(set) var lastError: (any Error)?
    /// How many pages have been loaded since the last reload.
    public private(set) var pagesLoaded = 0

    @ObservationIgnored private var fetch: Fetch
    @ObservationIgnored private var cursor: String?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var loadedKey: AnyHashable?

    /// The first page came and the listing has nothing. `false` before any page: a screen that
    /// has not loaded yet is not an empty one.
    public var isKnownEmpty: Bool {
        pagesLoaded > 0 && items.isEmpty && !isLoading && lastError == nil
    }

    public init(fetch: @escaping Fetch) {
        self.fetch = fetch
    }

    /// Loads the next page, unless one is loading or there are no more.
    public func loadNext() async {
        guard !isLoading, hasMore else { return }
        isLoading = true
        lastError = nil
        let started = generation
        let usedCursor = cursor
        do {
            let page = try await fetch(usedCursor)
            guard started == generation else { return }
            items += page.items
            pagesLoaded += 1
            // A Worker that answers the same cursor again would make scrolling loop forever.
            if let next = page.nextCursor, next != usedCursor, !page.items.isEmpty {
                cursor = next
            } else {
                cursor = nil
                hasMore = false
            }
        } catch {
            guard started == generation else { return }
            // A load cancelled along with its screen is not a failure: the next one asks again.
            if !(error is CancellationError) { lastError = error }
        }
        if started == generation { isLoading = false }
    }

    /// Loads the next page when `item` is one of the last `threshold` loaded.
    public func loadMoreIfNeeded(after item: Item, threshold: Int = 5) async {
        guard let index = items.lastIndex(where: { $0.id == item.id }), index >= items.count - threshold else { return }
        await loadNext()
    }

    /// Loads the listing that `key` names (an app and its filters, say) from its first page,
    /// unless it is the one already loaded: a screen that comes back on top keeps its pages and
    /// its place. `reload` always starts over.
    public func load(_ key: some Hashable, fetch newFetch: @escaping Fetch) async {
        let key = AnyHashable(key)
        if key == loadedKey, pagesLoaded > 0 { return }
        loadedKey = key
        await reload(fetch: newFetch)
    }

    /// Starts over from the first page, optionally with another fetch (for new filters).
    public func reload(fetch newFetch: Fetch? = nil) async {
        generation += 1
        if let newFetch { fetch = newFetch }
        items = []
        cursor = nil
        hasMore = true
        isLoading = false
        lastError = nil
        pagesLoaded = 0
        await loadNext()
    }

    /// Fetches every page into one array, up to `maxPages`. For small listings and exports.
    public static func collect(maxPages: Int = 100, _ fetch: Fetch) async throws -> [Item] {
        var all: [Item] = []
        var cursor: String?
        for _ in 0..<maxPages {
            let page = try await fetch(cursor)
            all += page.items
            guard let next = page.nextCursor, next != cursor, !page.items.isEmpty else { break }
            cursor = next
        }
        return all
    }
}
