// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import SwiftData

@Model
final class Subscription {
    @Attribute(.unique) var channelID: String
    var name: String
    var avatar: URL?
    var addedAt: Date

    init(channelID: String, name: String, avatar: URL? = nil) {
        self.channelID = channelID
        self.name = name
        self.avatar = avatar
        addedAt = .now
    }

    var channel: Channel { Channel(id: channelID, name: name, avatar: avatar) }
}

@Model
final class HistoryEntry {
    @Attribute(.unique) var videoID: String
    var title: String
    var channelName: String
    var channelID: String?
    var duration: String?
    var watchedAt: Date
    /// Seconds to resume from, 0 once finished.
    var position: Double

    init(video: Video) {
        videoID = video.id
        title = video.title
        channelName = video.channelName
        channelID = video.channelID
        duration = video.duration
        watchedAt = .now
        position = 0
    }

    var video: Video {
        Video(id: videoID, title: title, channelName: channelName, channelID: channelID, duration: duration)
    }
}

@Model
final class SearchEntry {
    @Attribute(.unique) var query: String
    var date: Date

    init(query: String) {
        self.query = query
        date = .now
    }
}

@Model
final class LocalPlaylist {
    var name: String
    var createdAt: Date
    @Relationship(deleteRule: .cascade, inverse: \PlaylistEntry.playlist) var entries: [PlaylistEntry] = []

    init(name: String) {
        self.name = name
        createdAt = .now
    }

    /// Relationships have no order of their own.
    var sortedEntries: [PlaylistEntry] { entries.sorted { $0.order < $1.order } }
}

@Model
final class PlaylistEntry {
    var videoID: String
    var title: String
    var channelName: String
    var channelID: String?
    var duration: String?
    var order: Int
    var playlist: LocalPlaylist?

    init(video: Video, order: Int) {
        videoID = video.id
        title = video.title
        channelName = video.channelName
        channelID = video.channelID
        duration = video.duration
        self.order = order
    }

    var video: Video {
        Video(id: videoID, title: title, channelName: channelName, channelID: channelID, duration: duration)
    }
}

@Model
final class DownloadedFile {
    @Attribute(.unique) var fileName: String
    var videoID: String
    var title: String
    var channelName: String
    var channelID: String?
    var quality: String
    var isAudio: Bool
    var size: Int64
    var addedAt: Date

    init(fileName: String, video: Video, quality: String, isAudio: Bool, size: Int64) {
        self.fileName = fileName
        videoID = video.id
        title = video.title
        channelName = video.channelName
        channelID = video.channelID
        self.quality = quality
        self.isAudio = isAudio
        self.size = size
        addedAt = .now
    }

    var video: Video { Video(id: videoID, title: title, channelName: channelName, channelID: channelID) }
    var url: URL { DownloadManager.folder.appending(path: fileName) }
}

extension ModelContext {
    func subscription(_ channelID: String) -> Subscription? {
        var descriptor = FetchDescriptor<Subscription>(predicate: #Predicate { $0.channelID == channelID })
        descriptor.fetchLimit = 1
        return try? fetch(descriptor).first
    }

    func toggleSubscription(_ channel: Channel) {
        if let existing = subscription(channel.id) {
            delete(existing)
        } else {
            insert(Subscription(channelID: channel.id, name: channel.name, avatar: channel.avatar))
        }
        try? save()
    }

    func history(_ videoID: String) -> HistoryEntry? {
        var descriptor = FetchDescriptor<HistoryEntry>(predicate: #Predicate { $0.videoID == videoID })
        descriptor.fetchLimit = 1
        return try? fetch(descriptor).first
    }

    /// Adds the video to the history, or moves it to the top while keeping its position.
    func recordWatch(_ video: Video) {
        if let entry = history(video.id) {
            entry.watchedAt = .now
            if !video.title.isEmpty { entry.title = video.title }
        } else {
            insert(HistoryEntry(video: video))
        }
        try? save()
    }

    func recordSearch(_ query: String) {
        // Inserting an existing unique value updates that entry
        insert(SearchEntry(query: query))
        try? save()
    }

    func add(_ videos: [Video], to playlist: LocalPlaylist) {
        var order = (playlist.entries.map(\.order).max() ?? -1) + 1
        for video in videos {
            let entry = PlaylistEntry(video: video, order: order)
            insert(entry)
            entry.playlist = playlist
            order += 1
        }
        try? save()
    }

    func downloads(of videoID: String) -> [DownloadedFile] {
        (try? fetch(FetchDescriptor<DownloadedFile>(predicate: #Predicate { $0.videoID == videoID }))) ?? []
    }
}
