// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// A video in a list: tap to play, hold for everything else.
struct VideoRow: View {
    let video: Video
    var subtitle: String?
    /// Replaces the default of playing only this video.
    var action: (() -> Void)?

    @Environment(PlayerController.self) private var player
    @State private var sheet: Sheet?

    private enum Sheet: Identifiable {
        case playlist, download
        var id: Self { self }
    }

    var body: some View {
        Button {
            if let action { action() } else { player.play(video) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Thumbnail(url: video.thumbnail, badge: video.isLive ? String(localized: "LIVE") : video.duration,
                          highlighted: video.isLive)
                    .frame(width: 144)
                VStack(alignment: .leading, spacing: 4) {
                    Text(video.title).font(.subheadline.weight(.medium)).lineLimit(2)
                    if !video.channelName.isEmpty { Text(video.channelName).lineLimit(1) }
                    if let details = subtitle ?? (video.details.isEmpty ? nil : video.details) {
                        Text(details).lineLimit(1)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary, .primary)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .contextMenu { VideoMenu(video: video, addToPlaylist: { sheet = .playlist }, download: { sheet = .download }) }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .playlist: AddToPlaylistView(videos: [video])
            case .download: DownloadOptionsView(video: video)
            }
        }
    }
}

private struct VideoMenu: View {
    let video: Video
    let addToPlaylist: () -> Void
    let download: () -> Void
    @Environment(PlayerController.self) private var player
    @Environment(Router.self) private var router

    var body: some View {
        Button("Play audio only", systemImage: "headphones") { player.play(video, audioOnly: true) }
        if player.current != nil {
            Button("Play next", systemImage: "text.insert") { player.enqueue(video, next: true) }
            Button("Add to queue", systemImage: "text.append") { player.enqueue(video, next: false) }
        }
        Button("Add to playlist", systemImage: "text.badge.plus", action: addToPlaylist)
        if !video.isLive { Button("Download", systemImage: "arrow.down.circle", action: download) }
        ShareLink(item: video.link)
        if let id = video.channelID {
            Button("Go to channel", systemImage: "person.crop.circle") {
                player.isExpanded = false
                router.open(.channel(Channel(id: id, name: video.channelName)))
            }
        }
    }
}

struct Thumbnail: View {
    let url: URL?
    var badge: String?
    var highlighted = false

    var body: some View {
        RemoteImage(url: url)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Text(badge)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(highlighted ? AnyShapeStyle(.red) : AnyShapeStyle(.black.opacity(0.75)), in: .rect(cornerRadius: 4))
                        .padding(5)
                }
            }
            .clipShape(.rect(cornerRadius: 8))
    }
}

struct Avatar: View {
    let url: URL?
    let name: String
    var size: CGFloat = 44

    var body: some View {
        RemoteImage(url: url)
            .overlay {
                if url == nil {
                    Text(name.prefix(1).uppercased()).font(.system(size: size * 0.45, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            .frame(width: size, height: size)
            .clipShape(.circle)
            .accessibilityHidden(true)
    }
}

struct ItemRow: View {
    let item: Item

    var body: some View {
        switch item {
        case .video(let video):
            VideoRow(video: video)
        case .channel(let channel):
            NavigationLink(value: Route.channel(channel)) { ChannelRow(channel: channel) }
        case .playlist(let playlist):
            NavigationLink(value: Route.playlist(playlist)) {
                HStack(alignment: .top, spacing: 12) {
                    Thumbnail(url: playlist.thumbnail, badge: playlist.count).frame(width: 144)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(playlist.title).font(.subheadline.weight(.medium)).lineLimit(2)
                        Text(playlist.details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
    }
}

struct ChannelRow: View {
    let channel: Channel

    var body: some View {
        HStack(spacing: 12) {
            Avatar(url: channel.avatar, name: channel.name)
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.name).font(.body.weight(.medium)).lineLimit(1)
                if !channel.details.isEmpty {
                    Text(channel.details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }
}

/// Last row of an endless list: loads more once it is visible and shows errors with a retry.
struct PagerFooter<Element: Identifiable & Sendable>: View where Element.ID: Sendable {
    let pager: Pager<Element>

    var body: some View {
        if let error = pager.error {
            VStack(spacing: 8) {
                Text(error).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Try again") { Task { await pager.loadMore() } }.buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
        } else if pager.hasMore {
            ProgressView()
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
                // A new id per page and list, as the row itself can stay on screen when they change
                .id([AnyHashable(ObjectIdentifier(pager)), AnyHashable(pager.items.count)])
                .task { await pager.loadMore() }
        } else if pager.items.isEmpty {
            ContentUnavailableView("Nothing here", systemImage: "tray").listRowSeparator(.hidden)
        }
    }
}
