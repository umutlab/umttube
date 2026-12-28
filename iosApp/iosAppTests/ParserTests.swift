// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import umttube

/// Runs the parser on real responses. Tokens, addresses and commenters in them were replaced.
struct ParserTests {
    private func fixture(_ name: String) throws -> JSON {
        final class Token {}
        let url = try #require(Bundle(for: Token.self).url(forResource: name, withExtension: "json"))
        return try JSON(data: Data(contentsOf: url))
    }

    @Test func search() throws {
        let page = Parser.page(try fixture("search"))
        let videos = page.items.compactMap(\.video)
        #expect(videos.count >= 3)
        #expect(videos.allSatisfy { !$0.title.isEmpty && !$0.channelName.isEmpty && $0.channelID?.hasPrefix("UC") == true })
        let live = try #require(videos.first)
        #expect(live.isLive && live.duration == nil && live.channelName == "Lofi Girl")
        #expect(videos.contains { $0.duration != nil })
        #expect(page.continuation != nil)
    }

    @Test func searchChannelsAndPlaylists() throws {
        guard case .channel(let channel) = try #require(Parser.page(fixture("search_ch")).items.first) else {
            Issue.record("not a channel")
            return
        }
        #expect(channel.name == "Linus Tech Tips")
        #expect(channel.avatar?.scheme == "https")
        #expect(channel.details == "@LinusTechTips • 17M subscribers")

        guard case .playlist(let playlist) = try #require(Parser.page(fixture("search_pl")).items.first) else {
            Issue.record("not a playlist")
            return
        }
        #expect(playlist.count == "166 videos")
        #expect(playlist.thumbnail != nil)
    }

    @Test func channel() throws {
        let page = try Parser.channelPage(fixture("ch_vid"), id: "x")
        #expect(page.channel.id == "UC-lHJZR3Gqxm24_Vd_AJ5Yw")
        #expect(page.channel.details == "@PewDiePie • 109M subscribers • 4.6K videos")
        let video = try #require(page.items.items.first?.video)
        #expect(video.channelName == "PewDiePie" && video.channelID == page.channel.id)
        #expect(video.details == "5.7M views • 4 weeks ago" && video.duration == "27:51")
        #expect(page.items.continuation != nil)

        let more = Parser.page(try fixture("ch_vid_more"), owner: page.channel)
        #expect(!more.items.isEmpty && more.continuation != nil)
        #expect(try Parser.channelPage(fixture("ch_live"), id: "x").items.items.contains { $0.video?.isLive == true })
        #expect(try !Parser.channelPage(fixture("ch_pl"), id: "x").items.items.isEmpty)
    }

    @Test func missingChannelThrows() {
        #expect(throws: YouTubeError.self) { try Parser.channelPage(JSON([String: Any]()), id: "x") }
    }

    @Test func playlistContinuesWithItsOwnVideos() throws {
        let root = try fixture("playlist_big")
        let page = try Parser.playlistPage(root)
        #expect(page.items.items.count >= 4)
        let content = root["contents"]["twoColumnBrowseResultsRenderer"]["tabs"][0]["tabRenderer"]["content"]
        let section = content["sectionListRenderer"]["contents"][0]["itemSectionRenderer"]["contents"].array
        #expect(page.items.continuation == Parser.continuation(try #require(section.last)))
    }

    @Test func videoPage() throws {
        let page = Parser.videoPage(try fixture("next"))
        #expect(page.title == "Rick Astley - Never Gonna Give You Up (Official Video) (4K Remaster)")
        #expect(page.channel?.name == "Rick Astley" && page.channel?.id == "UCuAXFkgsw1L7xaCfnd5JJOw")
        #expect(page.views == "1,850,652,901 views" && page.date == "17 years ago" && page.likes == "19M")
        #expect(page.description.hasPrefix("The official video for"))
        #expect(page.commentsToken != nil)
        let related = try #require(page.related.first?.video)
        #expect(related.channelName == "Miki Matsubara Official \"stay with me\"" && related.details == "14M • 1y ago")
    }

    @Test func comments() throws {
        let page = Parser.comments(try fixture("comments"))
        #expect(page.items.count == 4 && page.continuation != nil)
        #expect(page.items[0].text == "Comment 1" && page.items[0].likes == "78K" && page.items[0].repliesToken != nil)
        let replies = Parser.comments(try fixture("replies"))
        #expect(!replies.items.isEmpty && replies.continuation != nil)
        #expect(replies.items.allSatisfy { $0.repliesToken == nil })
    }

    @Test func streams() throws {
        let root = try fixture("player")
        let info = try Parser.streamInfo(root, videoID: "dQw4w9WgXcQ")
        #expect(info.hls != nil && info.seconds == 213 && !info.isLive)
        let options = info.downloadOptions
        #expect(options.map { $0.video?.height } == [1080, 720, 480, 360, 240, 144, nil])
        #expect(options.allSatisfy { $0.audio.itag == 140 && $0.size != nil })
        #expect(throws: YouTubeError.self) { try Parser.streamInfo(root, videoID: "another0000") }
    }

    @Test func absurdSizesAreDropped() throws {
        let format = ["itag": 140, "mimeType": "audio/mp4", "url": "https://a.googlevideo.com/x",
                      "contentLength": "9223372036854775807"] as [String: Any]
        let info = try Parser.streamInfo(JSON([
            "playabilityStatus": ["status": "OK"], "videoDetails": ["videoId": "x"],
            "streamingData": ["adaptiveFormats": [format]],
        ]), videoID: "x")
        #expect(info.formats.count == 1 && info.formats[0].contentLength == nil)
    }

    @Test func mediaHosts() throws {
        #expect(Parser.isMediaHost(try #require(URL(string: "https://rr1---sn-a.googlevideo.com/x"))))
        #expect(!Parser.isMediaHost(try #require(URL(string: "http://rr1---sn-a.googlevideo.com/x"))))
        #expect(!Parser.isMediaHost(try #require(URL(string: "https://evilgooglevideo.com/x"))))
    }

    @Test func audioRendition() {
        let host = "https://manifest.googlevideo.com"
        let master = """
        #EXTM3U
        #EXT-X-MEDIA:URI="\(host)/low",TYPE=AUDIO,GROUP-ID="233",NAME="Default",DEFAULT=YES,AUTOSELECT=YES
        #EXT-X-MEDIA:URI="\(host)/high",TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES,AUTOSELECT=YES
        #EXT-X-MEDIA:URI="\(host)/dub",TYPE=AUDIO,GROUP-ID="300",NAME="Dub",DEFAULT=NO,AUTOSELECT=YES
        #EXT-X-MEDIA:URI="\(host)/text",TYPE=SUBTITLES,GROUP-ID="vtt",NAME="English",DEFAULT=NO
        """
        #expect(Parser.audioRendition(inMaster: master)?.path() == "/high")
        #expect(Parser.audioRendition(inMaster: "#EXTM3U") == nil)
    }

    @Test func feed() throws {
        let xml = """
        <?xml version="1.0"?><feed xmlns:yt="y" xmlns="a"><title>Channel</title><published>2008-11-25T00:46:52+00:00</published>
        <entry><yt:videoId>AOaLcLb3pEw</yt:videoId><yt:channelId>UCXuqSBlHAE6Xw-yeJA0Tunw</yt:channelId><title>A &amp; B</title>
        <author><name>Channel</name></author><published>2026-12-26T17:45:30+00:00</published></entry></feed>
        """
        let entry = try #require(FeedParser.parse(Data(xml.utf8)).first)
        #expect(entry.video.title == "A & B" && entry.video.channelName == "Channel")
        #expect(entry.published == Date(timeIntervalSince1970: 1_798_307_130))
        #expect(throws: (any Error).self) { try FeedParser.parse(Data("<html>".utf8)) }
    }
}
