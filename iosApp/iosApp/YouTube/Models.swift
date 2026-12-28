// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

nonisolated struct Video: Identifiable, Hashable, Codable, Sendable {
    let id: String
    var title: String
    var channelName = ""
    var channelID: String?
    /// Localised by YouTube, for example "14M • 1y ago".
    var details = ""
    var duration: String?
    var isLive = false

    var thumbnail: URL? { URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg") }
    var largeThumbnail: URL? { URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg") }
    var link: URL { URL(string: "https://www.youtube.com/watch?v=\(id)") ?? URL(filePath: "/") }
}

nonisolated struct Channel: Identifiable, Hashable, Codable, Sendable {
    let id: String
    var name: String
    var avatar: URL?
    var details = ""

    var link: String { "https://www.youtube.com/channel/\(id)" }
}

nonisolated struct Playlist: Identifiable, Hashable, Sendable {
    let id: String
    var title: String
    var details = ""
    var count: String?
    var thumbnail: URL?
}

nonisolated enum Item: Identifiable, Hashable, Sendable {
    case video(Video), channel(Channel), playlist(Playlist)

    var id: String {
        switch self {
        case .video(let video): "v" + video.id
        case .channel(let channel): "c" + channel.id
        case .playlist(let playlist): "p" + playlist.id
        }
    }

    var video: Video? { if case .video(let video) = self { video } else { nil } }
}

nonisolated struct Page<Element: Sendable>: Sendable {
    var items: [Element]
    var continuation: String?
}

nonisolated struct ChannelPage: Sendable {
    var channel: Channel
    var description: String
    var items: Page<Item>
}

nonisolated struct PlaylistPage: Sendable {
    var title: String?
    var items: Page<Item>
}

/// Everything around a video except its streams.
nonisolated struct VideoPage: Sendable {
    var title: String?
    var views: String?
    var date: String?
    var likes: String?
    var channel: Channel?
    var description: String
    var related: [Item]
    var commentsToken: String?
}

nonisolated struct Comment: Identifiable, Hashable, Sendable {
    let id: String
    var author: String
    var avatar: URL?
    var text: String
    var date: String
    var likes: String
    var replyCount: String
    var repliesToken: String?
}

nonisolated struct StreamFormat: Hashable, Sendable {
    let itag: Int
    let url: URL
    let mimeType: String
    let bitrate: Int
    let height: Int?
    let qualityLabel: String?
    let contentLength: Int64?
    let isDRC: Bool
    let isDefaultAudio: Bool
}

nonisolated struct StreamInfo: Sendable {
    let videoID: String
    let title: String
    let channelName: String
    let channelID: String?
    let seconds: Double
    let isLive: Bool
    let hls: URL?
    let formats: [StreamFormat]
}

nonisolated struct DownloadOption: Identifiable, Hashable, Sendable {
    let video: StreamFormat?
    let audio: StreamFormat

    var id: Int { video?.itag ?? audio.itag }
    var fileExtension: String { video == nil ? "m4a" : "mp4" }
    var size: Int64? {
        guard let audioSize = audio.contentLength else { return nil }
        guard let video else { return audioSize }
        return video.contentLength.map { $0 + audioSize }
    }
}

extension Video {
    /// Videos opened by link start with nothing but an id.
    nonisolated func filled(from stream: StreamInfo) -> Video {
        guard title.isEmpty else { return self }
        return Video(id: id, title: stream.title, channelName: stream.channelName, channelID: stream.channelID)
    }
}

extension StreamInfo {
    /// H.264 + AAC only: these can be muxed into an MP4 without re-encoding, on every device.
    nonisolated var downloadOptions: [DownloadOption] {
        let audio = formats
            .filter { $0.mimeType.hasPrefix("audio/mp4") && !$0.isDRC }
            .max { ($0.isDefaultAudio ? 1 : 0, $0.bitrate) < ($1.isDefaultAudio ? 1 : 0, $1.bitrate) }
        guard let audio, !isLive else { return [] }

        var best: [Int: StreamFormat] = [:]
        for format in formats where format.mimeType.hasPrefix("video/mp4") && format.mimeType.contains("avc1") {
            guard let height = format.height else { continue }
            if best[height].map({ $0.bitrate < format.bitrate }) ?? true { best[height] = format }
        }
        return best.sorted { $0.key > $1.key }.map { DownloadOption(video: $0.value, audio: audio) }
            + [DownloadOption(video: nil, audio: audio)]
    }
}

nonisolated enum YouTubeError: LocalizedError {
    case unavailable(String?)
    case http(Int)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .unavailable(let reason): reason ?? String(localized: "This content is not available.")
        case .http(let code): String(localized: "YouTube returned an error (\(code)).")
        case .badResponse: String(localized: "YouTube returned an unexpected response.")
        }
    }
}
