// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// A YouTube address pasted by the user or read from a subscription export.
nonisolated enum YouTubeLink: Equatable {
    case video(String), playlist(String), channel(String)
    /// Handles and custom names have to be resolved by YouTube.
    case name(URL)

    static func isVideoID(_ value: String) -> Bool { value.wholeMatch(of: /[A-Za-z0-9_-]{11}/) != nil }
    static func isChannelID(_ value: String) -> Bool { value.wholeMatch(of: /UC[A-Za-z0-9_-]{22}/) != nil }
    private static func isPlaylistID(_ value: String) -> Bool { value.wholeMatch(of: /[A-Za-z0-9_-]{2,64}/) != nil }

    init?(_ text: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard let parts = URLComponents(string: text), ["http", "https"].contains(parts.scheme?.lowercased()),
              let host = parts.host?.lowercased() else { return nil }
        let path = parts.path.split(separator: "/").map(String.init)
        func query(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }

        if host == "youtu.be" {
            guard let id = path.first, Self.isVideoID(id) else { return nil }
            self = .video(id)
            return
        }
        guard host == "youtube.com" || host.hasSuffix(".youtube.com"), let first = path.first else { return nil }
        switch first {
        case "watch":
            guard let id = query("v"), Self.isVideoID(id) else { return nil }
            self = .video(id)
        case "shorts", "live", "embed":
            guard path.count > 1, Self.isVideoID(path[1]) else { return nil }
            self = .video(path[1])
        case "playlist":
            guard let id = query("list"), Self.isPlaylistID(id) else { return nil }
            self = .playlist(id)
        case "channel":
            guard path.count > 1, Self.isChannelID(path[1]) else { return nil }
            self = .channel(path[1])
        default:
            guard first.hasPrefix("@") || (["c", "user"].contains(first) && path.count > 1) else { return nil }
            var address = URLComponents()
            address.scheme = "https"
            address.host = "www.youtube.com"
            address.path = "/" + (first.hasPrefix("@") ? first : "\(first)/\(path[1])")
            guard let url = address.url else { return nil }
            self = .name(url)
        }
    }
}
