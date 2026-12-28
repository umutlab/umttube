// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation

/// New videos of all subscriptions. This is a cache, so it lives in a file instead of the library.
@Observable
final class Feed {
    private(set) var videos: [FeedVideo] = []
    private(set) var isRefreshing = false
    private(set) var failedCount = 0
    private(set) var updatedAt: Date?

    @ObservationIgnored private var running: (ids: [String], task: Task<Void, Never>)?
    @ObservationIgnored private let file = URL.cachesDirectory.appending(path: "feed.json")
    private nonisolated static let limit = 500

    func restore() async {
        guard videos.isEmpty, let cached = await Self.read(file) else { return }
        videos = cached
    }

    /// Runs in its own task, so leaving the screen does not throw away what was loaded.
    func refresh(_ channelIDs: [String]) async {
        while let running {
            if running.ids != channelIDs { running.task.cancel() }
            await running.task.value
            if running.ids == channelIDs { return }
        }
        let task = Task {
            await update(channelIDs)
            running = nil
        }
        running = (channelIDs, task)
        await task.value
    }

    private func update(_ channelIDs: [String]) async {
        isRefreshing = true
        defer { isRefreshing = false }

        let result = await Self.load(channelIDs, cached: videos)
        guard !Task.isCancelled else { return }
        failedCount = result.failed
        if result.failed < channelIDs.count || channelIDs.isEmpty {
            videos = result.videos
            updatedAt = .now
            await Self.write(result.videos, to: file)
        }
    }

    @concurrent
    private static func load(_ channelIDs: [String], cached: [FeedVideo]) async -> (videos: [FeedVideo], failed: Int) {
        var loaded: [FeedVideo] = []
        var failed: Set<String> = []
        await withTaskGroup(of: (String, [FeedVideo]?).self) { group in
            var waiting = channelIDs.makeIterator()
            func startNext() {
                guard let id = waiting.next() else { return }
                group.addTask { (id, try? await YouTube.shared.feed(channelID: id)) }
            }
            // More at once does not finish sooner and risks being rate limited
            for _ in 0..<8 { startNext() }
            for await (id, videos) in group {
                if let videos { loaded += videos } else { failed.insert(id) }
                if !Task.isCancelled { startNext() }
            }
        }
        return (merge(loaded, cached: cached, keeping: failed), failed.count)
    }

    /// Channels that could not be loaded keep their older videos.
    nonisolated static func merge(_ loaded: [FeedVideo], cached: [FeedVideo], keeping failed: Set<String>) -> [FeedVideo] {
        let kept = cached.filter { failed.contains($0.video.channelID ?? "") }
        var seen = Set<String>()
        let sorted = (loaded + kept).filter { seen.insert($0.id).inserted }.sorted { $0.published > $1.published }
        return Array(sorted.prefix(limit))
    }

    @concurrent
    private static func read(_ file: URL) async -> [FeedVideo]? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([FeedVideo].self, from: $0) }
    }

    @concurrent
    private static func write(_ videos: [FeedVideo], to file: URL) async {
        try? JSONEncoder().encode(videos).write(to: file, options: .atomic)
    }
}
