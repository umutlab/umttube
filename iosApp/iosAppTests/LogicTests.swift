// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import umttube

struct LogicTests {
    @Test(arguments: [
        ("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=10", YouTubeLink.video("dQw4w9WgXcQ")),
        ("youtu.be/dQw4w9WgXcQ?si=x", .video("dQw4w9WgXcQ")),
        ("https://m.youtube.com/shorts/dQw4w9WgXcQ", .video("dQw4w9WgXcQ")),
        ("https://music.youtube.com/playlist?list=PLabc", .playlist("PLabc")),
        ("https://www.youtube.com/channel/UCXuqSBlHAE6Xw-yeJA0Tunw", .channel("UCXuqSBlHAE6Xw-yeJA0Tunw")),
    ])
    func links(text: String, expected: YouTubeLink) { #expect(YouTubeLink(text) == expected) }

    @Test(arguments: [
        "lofi", "https://example.com/watch?v=dQw4w9WgXcQ", "https://evilyoutube.com/watch?v=dQw4w9WgXcQ",
        "https://www.youtube.com/watch?v=../../x", "javascript://youtube.com/watch?v=dQw4w9WgXcQ", "",
    ])
    func notLinks(text: String) { #expect(YouTubeLink(text) == nil) }

    @Test func handle() throws {
        #expect(YouTubeLink("youtube.com/@name/videos") == .name(try #require(URL(string: "https://www.youtube.com/@name"))))
    }

    @Test func subscriptionsFromAndroid() throws {
        let json = """
        {"app_version":"0.29.5","app_version_int":1019,"subscriptions":[
        {"service_id":0,"url":"https://www.youtube.com/channel/UCXuqSBlHAE6Xw-yeJA0Tunw","name":"Linus"},
        {"service_id":1,"url":"https://soundcloud.com/x","name":"Other service"}]}
        """
        let transfer = try SubscriptionTransfer(data: Data(json.utf8))
        #expect(transfer.channels == [Channel(id: "UCXuqSBlHAE6Xw-yeJA0Tunw", name: "Linus")])

        // Android rejects unknown keys, so the names have to match exactly
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SubscriptionTransfer(channels: transfer.channels)))
        let root = try #require(object as? [String: Any])
        #expect(Set(root.keys) == ["app_version", "app_version_int", "subscriptions"])
        let entry = try #require((root["subscriptions"] as? [[String: Any]])?.first)
        #expect(Set(entry.keys) == ["service_id", "url", "name"])
    }

    @Test func downloadRanges() {
        let size = DownloadFile.chunkSize
        #expect(DownloadFile.ranges(of: 10) == [0...9])
        #expect(DownloadFile.ranges(of: size) == [0...size - 1])
        #expect(DownloadFile.ranges(of: size + 1) == [0...size - 1, size...size])
    }

    @Test func downloadNames() {
        #expect(DownloadFile.name(title: "a/b: \"c\"\n", videoID: "id", quality: "720p", extension: "mp4") == "a b c [id] 720p.mp4")
        #expect(DownloadFile.name(title: "../..", videoID: "id", quality: "q", extension: "m4a") == " .. [id] q.m4a"
            || !DownloadFile.name(title: "../..", videoID: "id", quality: "q", extension: "m4a").contains("/"))
        let long = DownloadFile.name(title: String(repeating: "👨‍👩‍👧‍👦", count: 200), videoID: "id", quality: "q", extension: "mp4")
        #expect(long.utf8.count < 255)
    }

    @Test func queueOrder() {
        #expect(QueueOrder.move(count: 4, from: [0], to: 3) == [1, 2, 0, 3])
        #expect(QueueOrder.move(count: 4, from: [3], to: 0) == [3, 0, 1, 2])
        #expect(QueueOrder.move(count: 4, from: [1, 2], to: 4) == [0, 3, 1, 2])
    }

    @Test func feedKeepsVideosOfFailedChannels() {
        func entry(_ id: String, _ channel: String, _ day: Double) -> FeedVideo {
            FeedVideo(video: Video(id: id, title: id, channelID: channel), published: Date(timeIntervalSince1970: day * 86400))
        }
        let merged = Feed.merge([entry("new", "a", 3)], cached: [entry("old", "a", 1), entry("kept", "b", 2)], keeping: ["b"])
        #expect(merged.map(\.id) == ["new", "kept"])
    }

    @Test func pagerSkipsRepeatedItemsAndKeepsErrors() async {
        func video(_ id: String) -> Video { Video(id: id, title: id) }
        var isOffline = false
        let pager = Pager<Video> { token in
            if isOffline { throw YouTubeError.http(500) }
            return token == nil ? Page(items: [video("a"), video("b")], continuation: "2")
                : Page(items: [video("b"), video("c")], continuation: nil)
        }
        await pager.loadFirst()
        #expect(pager.items.map(\.id) == ["a", "b"] && pager.hasMore)
        isOffline = true
        await pager.loadMore()
        #expect(pager.error != nil && pager.hasMore)
        isOffline = false
        await pager.loadMore()
        #expect(pager.items.map(\.id) == ["a", "b", "c"] && !pager.hasMore && pager.error == nil)
    }

    @Test func library() throws {
        let container = try ModelContainer(
            for: Subscription.self, HistoryEntry.self, SearchEntry.self, LocalPlaylist.self, DownloadedFile.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let library = container.mainContext
        let video = Video(id: "a", title: "A")
        library.recordWatch(video)
        library.history("a")?.position = 42
        library.recordWatch(video)
        #expect(try library.fetchCount(FetchDescriptor<HistoryEntry>()) == 1)
        #expect(library.history("a")?.position == 42)

        library.recordSearch("x")
        library.recordSearch("x")
        #expect(try library.fetchCount(FetchDescriptor<SearchEntry>()) == 1)

        let playlist = LocalPlaylist(name: "P")
        library.insert(playlist)
        library.add([video, Video(id: "b", title: "B")], to: playlist)
        library.add([video], to: playlist)
        #expect(playlist.sortedEntries.map(\.videoID) == ["a", "b", "a"])
        library.delete(playlist)
        try library.save()
        #expect(try library.fetchCount(FetchDescriptor<PlaylistEntry>()) == 0)

        library.toggleSubscription(Channel(id: "UC", name: "C"))
        #expect(library.subscription("UC") != nil)
        library.toggleSubscription(Channel(id: "UC", name: "C"))
        #expect(library.subscription("UC") == nil)
    }
}
