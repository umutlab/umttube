// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Pure functions from YouTube responses to models, tested against captured responses.
nonisolated enum Parser {

    // MARK: Lists

    /// Areas which hold their own items or tokens that do not belong to the main list.
    private static let ignoredAreas: Set<String> = [
        "header", "engagementPanels", "secondaryContents", "reelShelfRenderer", "gridShelfViewModel",
    ]

    /// - Parameter owner: channel whose page is being parsed, as its videos do not name it
    static func page(_ root: JSON, owner: Channel? = nil) -> Page<Item> {
        var items: [Item] = []
        var token: String?
        root.visit { key, node in
            if ignoredAreas.contains(key) { return true }
            switch key {
            case "videoRenderer", "compactVideoRenderer", "gridVideoRenderer", "playlistVideoRenderer":
                if let video = video(node, owner: owner) { items.append(.video(video)) }
            case "channelRenderer":
                if let channel = channel(node) { items.append(.channel(channel)) }
            case "lockupViewModel":
                if let item = lockup(node, owner: owner) { items.append(item) }
            case "continuationItemRenderer", "continuationItemViewModel":
                // Playlists have a second token for recommendations, the first one is the list's
                token = token ?? continuation(node)
            default:
                return false
            }
            return true
        }
        return Page(items: items, continuation: token)
    }

    static func continuation(_ node: JSON) -> String? {
        node.first("continuationCommand") { $0["token"].exists }["token"].string
    }

    static func video(_ node: JSON, owner: Channel? = nil) -> Video? {
        guard let id = node["videoId"].string, YouTubeLink.isVideoID(id), let title = node["title"].text
        else { return nil }
        let byline = [node["ownerText"], node["longBylineText"], node["shortBylineText"]].first { $0.exists }
        let views = node["shortViewCountText"].text ?? node["viewCountText"].text
        return Video(
            id: id,
            title: title,
            channelName: byline?.text ?? owner?.name ?? "",
            channelID: byline.flatMap(channelID) ?? owner?.id,
            details: [views, node["publishedTimeText"].text].compactMap(\.self).joined(separator: " • "),
            duration: node["lengthText"].text,
            isLive: node["badges"].array.contains {
                $0["metadataBadgeRenderer"]["style"].string == "BADGE_STYLE_TYPE_LIVE_NOW"
            }
        )
    }

    static func channel(_ node: JSON) -> Channel? {
        guard let id = node["channelId"].string, let name = node["title"].text else { return nil }
        // YouTube puts the subscriber count in videoCountText and the handle in subscriberCountText
        let details = [node["subscriberCountText"].text, node["videoCountText"].text]
        return Channel(id: id, name: name, avatar: node["thumbnail"]["thumbnails"].array.last?["url"].url,
                       details: details.compactMap(\.self).joined(separator: " • "))
    }

    static func lockup(_ node: JSON, owner: Channel? = nil) -> Item? {
        let metadata = node["metadata"]["lockupMetadataViewModel"]
        guard let id = node["contentId"].string, let type = node["contentType"].string,
              let title = metadata["title"].text else { return nil }
        var rows = metadata["metadata"]["contentMetadataViewModel"]["metadataRows"].array
            .map { $0["metadataParts"].array.compactMap { $0["text"].text } }
            .filter { !$0.isEmpty }
        let badge = node["contentImage"].first("thumbnailBadgeViewModel")

        switch type {
        case "LOCKUP_CONTENT_TYPE_VIDEO":
            guard YouTubeLink.isVideoID(id) else { return nil }
            var name = owner?.name ?? ""
            if owner == nil, rows.count > 1 { name = rows.removeFirst()[0] }
            let isLive = badge["badgeStyle"].string == "THUMBNAIL_OVERLAY_BADGE_STYLE_LIVE"
            return .video(Video(id: id, title: title, channelName: name,
                                channelID: owner?.id ?? channelID(metadata),
                                details: rows.joined().joined(separator: " • "),
                                duration: isLive ? nil : badge["text"].string, isLive: isLive))
        case "LOCKUP_CONTENT_TYPE_PLAYLIST", "LOCKUP_CONTENT_TYPE_PODCAST", "LOCKUP_CONTENT_TYPE_ALBUM":
            // The first row is the author, further rows preview the content
            return .playlist(Playlist(id: id, title: title,
                                      details: rows.first?.joined(separator: " • ") ?? "",
                                      count: badge["text"].string,
                                      thumbnail: node["contentImage"].first("sources")[0]["url"].url))
        default:
            return nil
        }
    }

    private static func channelID(_ node: JSON) -> String? {
        node.first("browseId") { $0.string?.hasPrefix("UC") == true }.string
    }

    // MARK: Pages

    static func channelPage(_ root: JSON, id: String) throws -> ChannelPage {
        let metadata = root["metadata"]["channelMetadataRenderer"]
        guard let name = metadata["title"].string else {
            throw YouTubeError.unavailable(root["alerts"][0]["alertRenderer"]["text"].text)
        }
        let rows = root["header"].first("contentMetadataViewModel")["metadataRows"].array
        let channel = Channel(
            id: metadata["externalId"].string ?? id, name: name,
            avatar: metadata["avatar"]["thumbnails"][0]["url"].url,
            details: rows.flatMap { $0["metadataParts"].array.compactMap { $0["text"].text } }.joined(separator: " • ")
        )
        return ChannelPage(channel: channel, description: metadata["description"].string ?? "",
                           items: page(root, owner: channel))
    }

    static func playlistPage(_ root: JSON) throws -> PlaylistPage {
        guard root["contents"].exists else {
            throw YouTubeError.unavailable(root["alerts"][0]["alertRenderer"]["text"].text)
        }
        return PlaylistPage(title: root["metadata"]["playlistMetadataRenderer"]["title"].string, items: page(root))
    }

    static func videoPage(_ root: JSON) -> VideoPage {
        let watch = root["contents"]["twoColumnWatchNextResults"]
        let contents = watch["results"]["results"]["contents"].array
        let primary = contents.lazy.map { $0["videoPrimaryInfoRenderer"] }.first(where: \.exists) ?? JSON(nil)
        let secondary = contents.lazy.map { $0["videoSecondaryInfoRenderer"] }.first(where: \.exists) ?? JSON(nil)
        let comments = contents.lazy.map { $0["itemSectionRenderer"] }
            .first { $0["sectionIdentifier"].string == "comment-item-section" } ?? JSON(nil)

        let owner = secondary["owner"]["videoOwnerRenderer"]
        var channel: Channel?
        if let id = channelID(owner), let name = owner["title"].text {
            channel = Channel(id: id, name: name, avatar: owner["thumbnail"]["thumbnails"].array.last?["url"].url,
                              details: owner["subscriberCountText"].text ?? "")
        }
        return VideoPage(
            title: primary["title"].text,
            views: primary["viewCount"]["videoViewCountRenderer"]["viewCount"].text,
            date: primary["relativeDateText"].text ?? primary["dateText"].text,
            likes: primary["videoActions"].first("likeButtonViewModel")
                .first("defaultButtonViewModel")["buttonViewModel"]["title"].string,
            channel: channel,
            description: secondary["attributedDescription"].text ?? "",
            related: page(watch["secondaryResults"]).items,
            commentsToken: continuation(comments)
        )
    }

    // MARK: Comments

    static func comments(_ root: JSON) -> Page<Comment> {
        var payloads: [String: JSON] = [:]
        for mutation in root["frameworkUpdates"]["entityBatchUpdate"]["mutations"].array {
            let payload = mutation["payload"]["commentEntityPayload"]
            if let key = payload["key"].string { payloads[key] = payload }
        }

        var comments: [Comment] = []
        var token: String?
        for endpoint in root["onResponseReceivedEndpoints"].array {
            let command = [endpoint["reloadContinuationItemsCommand"], endpoint["appendContinuationItemsAction"]]
                .first(where: \.exists)
            for item in command?["continuationItems"].array ?? [] {
                if item["continuationItemRenderer"].exists {
                    token = continuation(item)
                    continue
                }
                let thread = item["commentThreadRenderer"]
                let model = thread.exists ? thread["commentViewModel"]["commentViewModel"] : item["commentViewModel"]
                guard let key = model["commentKey"].string, let payload = payloads[key],
                      let id = payload["properties"]["commentId"].string else { continue }
                comments.append(Comment(
                    id: id,
                    author: payload["author"]["displayName"].string ?? "",
                    avatar: payload["author"]["avatarThumbnailUrl"].url,
                    text: payload["properties"]["content"].text ?? "",
                    date: payload["properties"]["publishedTime"].string ?? "",
                    likes: payload["toolbar"]["likeCountNotliked"].string ?? "",
                    replyCount: payload["toolbar"]["replyCount"].string ?? "",
                    repliesToken: continuation(thread["replies"])
                ))
            }
        }
        return Page(items: comments, continuation: token)
    }

    // MARK: Streams

    static func streamInfo(_ root: JSON, videoID: String) throws -> StreamInfo {
        let status = root["playabilityStatus"]
        guard status["status"].string == "OK" else { throw YouTubeError.unavailable(status["reason"].string) }
        let details = root["videoDetails"]
        // YouTube may answer blocked clients with a different "update your app" video
        guard details["videoId"].string == videoID else { throw YouTubeError.badResponse }

        let streams = root["streamingData"]
        let formats = streams["adaptiveFormats"].array.compactMap { node -> StreamFormat? in
            guard let itag = node["itag"].int, let mimeType = node["mimeType"].string,
                  let url = node["url"].url, isMediaHost(url) else { return nil }
            let track = node["audioTrack"]
            return StreamFormat(
                itag: itag, url: url, mimeType: mimeType, bitrate: node["bitrate"].int ?? 0,
                height: node["height"].int,
                // Sizes are added up and split into ranges later, so absurd ones must not get there
                contentLength: node["contentLength"].int.flatMap { 1...(1 << 40) ~= $0 ? Int64($0) : nil }, isDRC: node["isDrc"].bool,
                isDefaultAudio: !track.exists || track["audioIsDefault"].bool
            )
        }
        return StreamInfo(
            videoID: videoID,
            title: details["title"].string ?? "",
            channelName: details["author"].string ?? "",
            channelID: details["channelId"].string,
            seconds: Double(details["lengthSeconds"].int ?? 0),
            isLive: details["isLive"].bool,
            hls: streams["hlsManifestUrl"].url.flatMap { isMediaHost($0) ? $0 : nil },
            formats: formats
        )
    }

    static func isMediaHost(_ url: URL) -> Bool {
        url.scheme == "https" && (url.host()?.hasSuffix(".googlevideo.com") == true
            || url.host()?.hasSuffix(".youtube.com") == true)
    }

    /// Best audio-only rendition of an HLS master playlist, so listening does not download video.
    static func audioRendition(inMaster playlist: String) -> URL? {
        var best: (group: Int, isDefault: Bool, url: URL)?
        for line in playlist.split(whereSeparator: \.isNewline)
        where line.hasPrefix("#EXT-X-MEDIA:") && line.contains("TYPE=AUDIO") {
            guard let uri = line.firstMatch(of: /URI="([^"]+)"/)?.1, let url = URL(string: String(uri)),
                  isMediaHost(url) else { continue }
            // Group ids are itags, a higher one is a higher bitrate
            let group = line.firstMatch(of: /GROUP-ID="(\d+)"/).flatMap { Int($0.1) } ?? 0
            let isDefault = line.contains("DEFAULT=YES")
            if best.map({ (isDefault ? 1 : 0, group) > ($0.isDefault ? 1 : 0, $0.group) }) ?? true {
                best = (group, isDefault, url)
            }
        }
        return best?.url
    }
}
