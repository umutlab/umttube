// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation

/// An endless list which loads its next page on demand.
@Observable
final class Pager<Element: Identifiable & Sendable> where Element.ID: Sendable {
    private(set) var items: [Element] = []
    private(set) var isLoading = false
    private(set) var error: String?
    private(set) var hasMore = true

    @ObservationIgnored private var token: String?
    @ObservationIgnored private var seen = Set<Element.ID>()
    @ObservationIgnored private let load: (String?) async throws -> Page<Element>

    /// - Parameter load: receives `nil` for the first page and the page's token afterwards
    init(_ load: @escaping (String?) async throws -> Page<Element>) { self.load = load }

    // Swift before 6.4 crashes when optimizing this deinit: https://github.com/swiftlang/swift/issues/90385
    @_optimize(none) deinit {}

    func loadFirst() async {
        if items.isEmpty, hasMore { await loadMore() }
    }

    /// Loads the whole list, for actions which need every item.
    func loadAll() async {
        while hasMore, !Task.isCancelled {
            if isLoading {
                try? await Task.sleep(for: .milliseconds(100))
            } else {
                await loadMore()
                if error != nil { return }
            }
        }
    }

    func loadMore() async {
        guard !isLoading, hasMore else { return }
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            // Pages can consist of nothing but filtered out items, so go on until there is something
            for _ in 0..<3 {
                let page = try await load(token)
                // YouTube repeats items across pages, which would break list identity
                let new = page.items.filter { seen.insert($0.id).inserted }
                items += new
                token = page.continuation
                hasMore = token != nil
                if !new.isEmpty || !hasMore { return }
            }
            throw YouTubeError.badResponse
        } catch {
            if !error.isCancellation { self.error = error.localizedDescription }
        }
    }
}

extension Error {
    nonisolated var isCancellation: Bool { self is CancellationError || (self as? URLError)?.code == .cancelled }
}
