// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import AVKit
import SwiftUI

struct MiniPlayer: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
        if let video = player.current {
            HStack(spacing: 12) {
                Button { player.isExpanded = true } label: {
                    HStack(spacing: 12) {
                        Thumbnail(url: video.thumbnail).frame(width: 72)
                        VStack(alignment: .leading) {
                            Text(video.title).font(.footnote.weight(.medium)).lineLimit(1)
                            Text(video.channelName).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .accessibilityHint("Opens the player")
                PlayPauseButton().font(.title3).frame(width: 36, height: 44)
                Button("Close player", systemImage: "xmark") { player.stop() }.frame(width: 36, height: 44)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .padding(8)
            .background(.regularMaterial, in: .rect(cornerRadius: 14))
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
        }
    }
}

private struct PlayPauseButton: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
        if player.phase == .loading {
            ProgressView()
        } else {
            Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                player.togglePlayback()
            }
        }
    }
}

private struct PlayerSurface: UIViewControllerRepresentable {
    let controller: AVPlayerViewController

    func makeUIViewController(context: Context) -> AVPlayerViewController { controller }
    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {}
}

struct PlayerScreen: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
        VStack(spacing: 0) {
            PlayerSurface(controller: player.viewController)
                .aspectRatio(16 / 9, contentMode: .fit)
                .background(.black)
                .overlay {
                    switch player.phase {
                    case .loading:
                        ProgressView().tint(.white).controlSize(.large)
                    case .failed(let message):
                        VStack(spacing: 12) {
                            Text(message).multilineTextAlignment(.center)
                            Button("Try again") { player.retry() }.buttonStyle(.borderedProminent)
                        }
                        .foregroundStyle(.white)
                        .padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.black)
                    case .idle, .ready:
                        EmptyView()
                    }
                }
                .padding(.top, 20)
            if let video = player.current {
                VideoDetailView(video: video).id(video.id)
            }
        }
        .presentationDragIndicator(.visible)
    }
}

private struct VideoDetailView: View {
    let video: Video
    @Environment(PlayerController.self) private var player
    @Environment(Router.self) private var router
    @State private var page: VideoPage?
    @State private var error: String?
    @State private var isDescriptionShown = false
    @State private var sheet: Sheet?

    private enum Sheet: Identifiable {
        case comments(String), queue, playlist, download

        var id: String {
            switch self {
            case .comments: "comments"
            case .queue: "queue"
            case .playlist: "playlist"
            case .download: "download"
            }
        }
    }

    /// Videos opened by link only have an id until the page has loaded.
    private var filled: Video {
        guard video.title.isEmpty, let page else { return video }
        return Video(id: video.id, title: page.title ?? "", channelName: page.channel?.name ?? "", channelID: page.channel?.id)
    }

    var body: some View {
        List {
            VStack(alignment: .leading, spacing: 10) {
                Text(filled.title).font(.headline)
                if let page {
                    Text([page.views, page.date].compactMap(\.self).joined(separator: " • "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                actions
            }
            .listRowSeparator(.hidden)

            if let channel = page?.channel {
                HStack {
                    Button {
                        player.isExpanded = false
                        router.open(.channel(channel))
                    } label: { ChannelRow(channel: channel).contentShape(.rect) }
                        .buttonStyle(.plain)
                    Spacer()
                    SubscribeButton(channel: channel).controlSize(.small)
                }
            }
            if let page, !page.description.isEmpty {
                DisclosureGroup("Description", isExpanded: $isDescriptionShown) {
                    Text(Self.linked(page.description)).font(.footnote).textSelection(.enabled)
                }
            }
            if let token = page?.commentsToken {
                Button("Comments", systemImage: "text.bubble") { sheet = .comments(token) }
            }
            if let error {
                Text(error).font(.callout).foregroundStyle(.secondary)
            } else if let page {
                Section("Related") {
                    // Playlists would need the navigation of the tabs below this sheet
                    ForEach(page.related.compactMap(\.video)) { VideoRow(video: $0) }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .comments(let token): CommentsView(token: token)
            case .queue: QueueView()
            case .playlist: AddToPlaylistView(videos: [filled])
            case .download: DownloadOptionsView(video: filled)
            }
        }
        .task {
            do {
                page = try await YouTube.shared.videoPage(video.id)
                if video.title.isEmpty { player.updateCurrent(filled) }
            } catch {
                if !error.isCancellation { self.error = error.localizedDescription }
            }
        }
    }

    private var actions: some View {
        ScrollView(.horizontal) {
            HStack {
                Toggle("Audio only", systemImage: "headphones", isOn: Binding { player.audioOnly } set: { player.setAudioOnly($0) })
                    .toggleStyle(.button)
                if let likes = page?.likes { Label(likes, systemImage: "hand.thumbsup").font(.subheadline).padding(.horizontal, 6) }
                Button("Queue", systemImage: "list.bullet") { sheet = .queue }
                if !video.isLive { Button("Download", systemImage: "arrow.down.circle") { sheet = .download } }
                Button("Add to playlist", systemImage: "text.badge.plus") { sheet = .playlist }
                ShareLink(item: video.link)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .scrollIndicators(.hidden)
    }

    private static func linked(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return result }
        for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let url = match.url, ["http", "https"].contains(url.scheme), let range = Range(match.range, in: text),
                  let target = Range(range, in: result) else { continue }
            result[target].link = url
        }
        return result
    }
}

private struct QueueView: View {
    @Environment(PlayerController.self) private var player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                // The same video can be queued twice, so its position is part of the identity
                ForEach(Array(player.queue.enumerated()), id: \.offset) { position, video in
                    Button { player.jump(to: position) } label: {
                        HStack {
                            Thumbnail(url: video.thumbnail, badge: video.duration).frame(width: 96)
                            Text(video.title).font(.subheadline).lineLimit(2)
                            Spacer()
                            if position == player.index {
                                Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint).accessibilityLabel("Now playing")
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .deleteDisabled(position == player.index)
                }
                .onDelete { player.removeFromQueue($0) }
                .onMove { player.moveInQueue(from: $0, to: $1) }
            }
            .listStyle(.plain)
            .navigationTitle("Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { EditButton() }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct CommentsView: View {
    let token: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CommentList(token: token)
                .navigationTitle("Comments")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
                .navigationDestination(for: Comment.self) { comment in
                    CommentList(token: comment.repliesToken ?? "", parent: comment).navigationTitle("Replies")
                }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct CommentList: View {
    let parent: Comment?
    @State private var pager: Pager<Comment>

    init(token: String, parent: Comment? = nil) {
        self.parent = parent
        _pager = State(initialValue: Pager { next in try await YouTube.shared.comments(next ?? token) })
    }

    var body: some View {
        List {
            if let parent { CommentRow(comment: parent) }
            ForEach(pager.items) { comment in
                if comment.repliesToken != nil {
                    NavigationLink(value: comment) { CommentRow(comment: comment) }
                } else {
                    CommentRow(comment: comment)
                }
            }
            PagerFooter(pager: pager)
        }
        .listStyle(.plain)
    }
}

private struct CommentRow: View {
    let comment: Comment

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Avatar(url: comment.avatar, name: comment.author, size: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(comment.author) • \(comment.date)").font(.caption).foregroundStyle(.secondary)
                Text(comment.text).font(.subheadline).textSelection(.enabled)
                HStack(spacing: 14) {
                    if !comment.likes.isEmpty { Label(comment.likes, systemImage: "hand.thumbsup") }
                    if !comment.replyCount.isEmpty, comment.replyCount != "0" {
                        Label(comment.replyCount, systemImage: "bubble.left.and.bubble.right")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
