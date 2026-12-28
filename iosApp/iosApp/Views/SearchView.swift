// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftData
import SwiftUI

struct SearchView: View {
    @Environment(\.modelContext) private var library
    @Environment(PlayerController.self) private var player
    @Environment(Router.self) private var router
    @Query(sort: \SearchEntry.date, order: .reverse) private var recent: [SearchEntry]

    @State private var text = ""
    @State private var filter = YouTube.SearchFilter.all
    @State private var submitted: String?
    @State private var results: Pager<Item>?
    @State private var linkError: String?

    var body: some View {
        List {
            if let results {
                ForEach(results.items) { ItemRow(item: $0) }
                PagerFooter(pager: results)
            } else {
                ForEach(recent.prefix(30)) { entry in
                    Button { submit(entry.query) } label: {
                        Label(entry.query, systemImage: "clock.arrow.circlepath").foregroundStyle(.primary)
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { library.delete(entry) }
                    }
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if results == nil, recent.isEmpty {
                ContentUnavailableView("Search YouTube", systemImage: "magnifyingglass",
                                       description: Text("Enter a name or paste a YouTube link."))
            }
        }
        .navigationTitle("Search")
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Videos, channels or a link")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .searchScopes($filter, activation: .onSearchPresentation) {
            Text("All").tag(YouTube.SearchFilter.all)
            Text("Videos").tag(YouTube.SearchFilter.videos)
            Text("Channels").tag(YouTube.SearchFilter.channels)
            Text("Playlists").tag(YouTube.SearchFilter.playlists)
        }
        .onSubmit(of: .search) { submit(text) }
        .onChange(of: filter) { if let submitted { load(submitted) } }
        .onChange(of: text) { if text.isEmpty { results = nil; submitted = nil } }
        .alert("Link could not be opened", isPresented: Binding { linkError != nil } set: { if !$0 { linkError = nil } }) {
        } message: {
            Text(linkError ?? "")
        }
    }

    private func submit(_ query: String) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        if let link = YouTubeLink(query) { return open(link) }
        text = query
        submitted = query
        if Prefs.bool(Prefs.searchHistory) { library.recordSearch(query) }
        load(query)
    }

    private func load(_ query: String) {
        let filter = filter
        results = Pager { token in
            if let token { return try await YouTube.shared.moreSearch(token) }
            return try await YouTube.shared.search(query, filter: filter)
        }
    }

    private func open(_ link: YouTubeLink) {
        switch link {
        case .video(let id): player.play(Video(id: id, title: ""))
        case .channel(let id): router.open(.channel(Channel(id: id, name: "")))
        case .playlist(let id): router.open(.playlist(Playlist(id: id, title: "")))
        case .name(let url):
            Task {
                do {
                    router.open(.channel(Channel(id: try await YouTube.shared.resolveChannel(url), name: "")))
                } catch {
                    linkError = error.localizedDescription
                }
            }
        }
    }
}
