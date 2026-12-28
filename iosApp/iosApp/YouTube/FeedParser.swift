// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

nonisolated struct FeedVideo: Identifiable, Hashable, Codable, Sendable {
    let video: Video
    let published: Date

    var id: String { video.id }
}

/// Reads a channel's RSS feed, which is much smaller than its page and has exact dates.
nonisolated final class FeedParser: NSObject, XMLParserDelegate {
    private var videos: [FeedVideo] = []
    private var fields: [String: String]?
    private var text = ""

    static func parse(_ data: Data) throws -> [FeedVideo] {
        let delegate = FeedParser()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else { throw parser.parserError ?? YouTubeError.badResponse }
        return delegate.videos
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        if name == "entry" { fields = [:] }
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if fields != nil { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard let entry = fields else { return }
        switch name {
        case "yt:videoId", "yt:channelId", "title", "name", "published":
            fields?[name] = text
        case "entry":
            if let id = entry["yt:videoId"], YouTubeLink.isVideoID(id), let title = entry["title"],
               let published = entry["published"].flatMap({ try? Date($0, strategy: .iso8601) }) {
                videos.append(FeedVideo(
                    video: Video(id: id, title: title, channelName: entry["name"] ?? "", channelID: entry["yt:channelId"]),
                    published: published
                ))
            }
            fields = nil
        default:
            break
        }
    }
}
