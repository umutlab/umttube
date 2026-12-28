// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Client for the same internal API the Android app uses through NewPipeExtractor.
nonisolated struct YouTube: Sendable {
    static let shared = YouTube()

    enum SearchFilter: String, CaseIterable, Sendable {
        case all = "", videos = "EgIQAQ==", channels = "EgIQAg==", playlists = "EgIQAw=="
    }

    enum ChannelTab: String, CaseIterable, Sendable {
        case videos = "EgZ2aWRlb3PyBgQKAjoA", live = "EgdzdHJlYW1z8gYECgJ6AA==", playlists = "EglwbGF5bGlzdHPyBgQKAkIA"
    }

    /// Client identities, kept in line with NewPipeExtractor's ClientsConstants.
    private enum Client {
        case web, visionOS

        var fields: [String: String] {
            switch self {
            case .web:
                ["clientName": "WEB", "clientVersion": "2.20260805.01.00", "platform": "DESKTOP"]
            case .visionOS:
                // Returns an HLS playlist, which AVPlayer handles natively
                ["clientName": "VISIONOS", "clientVersion": "1.04", "clientScreen": "WATCH", "platform": "MOBILE",
                 "deviceMake": "Apple", "deviceModel": "RealityDevice17,1", "osName": "visionOS",
                 "osVersion": "26.6.0.23O770"]
            }
        }

        var headers: [String: String] {
            switch self {
            case .web:
                ["X-YouTube-Client-Name": "1", "X-YouTube-Client-Version": "2.20260805.01.00",
                 "Origin": "https://www.youtube.com"]
            case .visionOS:
                ["X-Goog-Api-Format-Version": "2", "User-Agent":
                    "com.google.visionos.youtube/1.04(RealityDevice17,1; U; CPU visionOS 26_6_0 like Mac OS X; US)"]
            }
        }
    }

    /// YouTube ties a session to this value; it is kept in memory only and never stored.
    private actor Visitor {
        private var id: String?
        func current() -> String? { id }
        func set(_ value: String?) { id = value }
    }

    private let visitor = Visitor()
    private let session: URLSession = {
        // Ephemeral and without cookies, so nothing links requests across launches
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.timeoutIntervalForRequest = 20
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    // MARK: Requests

    func search(_ query: String, filter: SearchFilter) async throws -> Page<Item> {
        var body = ["query": query]
        if filter != .all { body["params"] = filter.rawValue }
        return try await call("search", body) { Parser.page($0) }
    }

    func moreSearch(_ token: String) async throws -> Page<Item> {
        try await call("search", ["continuation": token]) { Parser.page($0) }
    }

    func channel(_ id: String, tab: ChannelTab) async throws -> ChannelPage {
        try await call("browse", ["browseId": id, "params": tab.rawValue]) { try Parser.channelPage($0, id: id) }
    }

    func playlist(_ id: String) async throws -> PlaylistPage {
        try await call("browse", ["browseId": "VL" + id]) { try Parser.playlistPage($0) }
    }

    func moreBrowse(_ token: String, owner: Channel? = nil) async throws -> Page<Item> {
        try await call("browse", ["continuation": token]) { Parser.page($0, owner: owner) }
    }

    func videoPage(_ id: String) async throws -> VideoPage {
        try await call("next", ["videoId": id]) { Parser.videoPage($0) }
    }

    func comments(_ token: String) async throws -> Page<Comment> {
        try await call("next", ["continuation": token]) { Parser.comments($0) }
    }

    /// Finds the channel behind a handle such as `/@name`.
    func resolveChannel(_ url: URL) async throws -> String {
        try await call("navigation/resolve_url", ["url": url.absoluteString]) {
            guard let id = $0["endpoint"]["browseEndpoint"]["browseId"].string, YouTubeLink.isChannelID(id)
            else { throw YouTubeError.unavailable(nil) }
            return id
        }
    }

    func streams(_ id: String) async throws -> StreamInfo {
        do {
            return try await requestStreams(id)
        } catch YouTubeError.unavailable {
            // An outdated visitor id gets rejected too, so try once with a new one
            await visitor.set(nil)
            return try await requestStreams(id)
        }
    }

    private func requestStreams(_ id: String) async throws -> StreamInfo {
        if await visitor.current() == nil {
            let value = try await call("visitor_id", [:], client: .visionOS) {
                $0["responseContext"]["visitorData"].string
            }
            await visitor.set(value)
        }
        return try await call("player", ["videoId": id], client: .visionOS, visitorID: visitor.current()) {
            try Parser.streamInfo($0, videoID: id)
        }
    }

    func audioRendition(of master: URL) async throws -> URL? {
        let (data, response) = try await session.data(from: master)
        try Self.check(response)
        return Parser.audioRendition(inMaster: String(decoding: data, as: UTF8.self))
    }

    func feed(channelID: String) async throws -> [FeedVideo] {
        var address = URLComponents(string: "https://www.youtube.com/feeds/videos.xml")
        address?.queryItems = [URLQueryItem(name: "channel_id", value: channelID)]
        guard let url = address?.url else { throw YouTubeError.badResponse }
        let (data, response) = try await session.data(from: url)
        try Self.check(response)
        return try FeedParser.parse(data)
    }

    // MARK: Transport

    /// Runs off the main actor: responses reach 1 MB, so parsing would drop frames there.
    @concurrent
    private func call<Result: Sendable>(
        _ endpoint: String, _ body: [String: String], client: Client = .web, visitorID: String? = nil,
        parse: @Sendable (JSON) throws -> Result
    ) async throws -> Result {
        let host = client == .web ? "www.youtube.com" : "youtubei.googleapis.com"
        guard let url = URL(string: "https://\(host)/youtubei/v1/\(endpoint)?prettyPrint=false")
        else { throw YouTubeError.badResponse }

        var fields = client.fields
        fields["hl"] = Locale.current.language.languageCode?.identifier ?? "en"
        fields["gl"] = Locale.current.region?.identifier ?? "US"
        fields["visitorData"] = visitorID
        var payload: [String: Any] = body
        payload["context"] = ["client": fields]
        if endpoint == "player" {
            payload["contentCheckOk"] = true
            payload["racyCheckOk"] = true
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in client.headers { request.setValue(value, forHTTPHeaderField: name) }

        let (data, response) = try await session.data(for: request)
        try Self.check(response)
        try Task.checkCancellation()
        return try parse(JSON(data: data))
    }

    private static func check(_ response: URLResponse) throws {
        guard let code = (response as? HTTPURLResponse)?.statusCode else { throw YouTubeError.badResponse }
        guard code == 200 else { throw YouTubeError.http(code) }
    }
}
