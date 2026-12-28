// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftData
import SwiftUI

struct FeedView: View {
    @Environment(Feed.self) private var feed
    @Environment(Router.self) private var router
    @Query private var subscriptions: [Subscription]

    private var channelIDs: [String] { subscriptions.map(\.channelID).sorted() }

    var body: some View {
        let subscribed = Set(channelIDs)
        List {
            if feed.failedCount > 0 {
                Label("\(feed.failedCount) channels could not be updated", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(feed.videos.filter { subscribed.contains($0.video.channelID ?? "") }) { entry in
                VideoRow(video: entry.video, subtitle: entry.published.formatted(.relative(presentation: .named)))
            }
        }
        .listStyle(.plain)
        .overlay {
            if subscriptions.isEmpty {
                ContentUnavailableView {
                    Label("No subscriptions yet", systemImage: "play.square.stack")
                } description: {
                    Text("Subscribe to channels to see their new videos here. You need no account.")
                } actions: {
                    Button("Search channels") { router.tab = .search }.buttonStyle(.borderedProminent)
                    Button("Import from Android") { router.tab = .settings }
                }
            } else if feed.videos.isEmpty, feed.isRefreshing {
                ProgressView()
            }
        }
        .navigationTitle("Feed")
        .refreshable { await feed.refresh(channelIDs) }
        .task(id: channelIDs) {
            await feed.restore()
            // Switching tabs should not load everything again
            if let updated = feed.updatedAt, Date.now.timeIntervalSince(updated) < 600,
               subscribed.isSubset(of: feed.videos.compactMap(\.video.channelID)) { return }
            if !channelIDs.isEmpty { await feed.refresh(channelIDs) }
        }
    }
}
