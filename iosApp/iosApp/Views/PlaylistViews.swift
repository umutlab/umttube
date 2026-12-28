// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftData
import SwiftUI

struct PlaylistView: View {
    let playlist: Playlist
    @Environment(PlayerController.self) private var player
    @State private var title: String?
    @State private var pager: Pager<Item>?
    @State private var isSaving = false

    private var videos: [Video] { pager?.items.compactMap(\.video) ?? [] }

    var body: some View {
        List {
            if let pager {
                if !pager.items.isEmpty { PlayAllButtons(videos: videos) }
                ForEach(pager.items) { item in
                    if let video = item.video {
                        VideoRow(video: video) {
                            let videos = videos
                            player.play(videos, at: videos.firstIndex(of: video) ?? 0)
                        }
                    }
                }
                PagerFooter(pager: pager)
            }
        }
        .listStyle(.plain)
        .navigationTitle(title ?? playlist.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Add to playlist", systemImage: "text.badge.plus") { isSaving = true }.disabled(videos.isEmpty)
        }
        .sheet(isPresented: $isSaving) { AddToPlaylistView(videos: videos) }
        .onAppear {
            guard pager == nil else { return }
            pager = Pager { token in
                if let token { return try await YouTube.shared.moreBrowse(token) }
                let page = try await YouTube.shared.playlist(playlist.id)
                title = page.title
                return page.items
            }
        }
    }
}

struct PlayAllButtons: View {
    let videos: [Video]
    @Environment(PlayerController.self) private var player

    var body: some View {
        HStack {
            Button { player.play(videos) } label: {
                Label("Play all", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            Button { player.play(videos.shuffled()) } label: {
                Label("Shuffle", systemImage: "shuffle").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .listRowSeparator(.hidden)
    }
}

struct LocalPlaylistView: View {
    let playlist: LocalPlaylist
    @Environment(\.modelContext) private var library
    @Environment(PlayerController.self) private var player

    var body: some View {
        let entries = playlist.sortedEntries
        List {
            if !entries.isEmpty { PlayAllButtons(videos: entries.map(\.video)) }
            ForEach(entries) { entry in
                VideoRow(video: entry.video) {
                    player.play(entries.map(\.video), at: entries.firstIndex(of: entry) ?? 0)
                }
            }
            .onDelete { offsets in
                for offset in offsets { library.delete(entries[offset]) }
                try? library.save()
            }
            .onMove { offsets, destination in
                var moved = entries
                moved.move(fromOffsets: offsets, toOffset: destination)
                for (order, entry) in moved.enumerated() { entry.order = order }
                try? library.save()
            }
        }
        .listStyle(.plain)
        .overlay {
            if entries.isEmpty {
                ContentUnavailableView("Empty playlist", systemImage: "music.note.list",
                                       description: Text("Hold a video to add it."))
            }
        }
        .navigationTitle(playlist.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
    }
}

struct AddToPlaylistView: View {
    let videos: [Video]
    @Environment(\.modelContext) private var library
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \LocalPlaylist.createdAt, order: .reverse) private var playlists: [LocalPlaylist]
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("New playlist") {
                    HStack {
                        TextField("Name", text: $name).onSubmit(create)
                        Button("Create", action: create).disabled(trimmedName.isEmpty)
                    }
                }
                if !playlists.isEmpty {
                    Section("Playlists") {
                        ForEach(playlists) { playlist in
                            Button {
                                library.add(videos, to: playlist)
                                dismiss()
                            } label: {
                                LabeledContent(playlist.name, value: playlist.entries.count.formatted())
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                }
            }
            .navigationTitle("Add to playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    private func create() {
        guard !trimmedName.isEmpty else { return }
        let playlist = LocalPlaylist(name: trimmedName)
        library.insert(playlist)
        library.add(videos, to: playlist)
        dismiss()
    }
}
