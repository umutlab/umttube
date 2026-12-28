// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import Observation
import SwiftUI

enum AppTab: Hashable { case feed, search, library, settings }

enum Route: Hashable {
    case channel(Channel), playlist(Playlist), localPlaylist(LocalPlaylist)
    case subscriptions, history, downloads
}

@Observable
final class Router {
    var tab = AppTab.feed
    var paths: [AppTab: [Route]] = [:]

    func open(_ route: Route) { paths[tab, default: []].append(route) }
}

struct RootView: View {
    @State var storageFailed: Bool
    @Environment(Router.self) private var router
    @Environment(PlayerController.self) private var player

    var body: some View {
        @Bindable var router = router
        @Bindable var player = player
        TabView(selection: $router.tab) {
            Tab("Feed", systemImage: "play.square.stack", value: AppTab.feed) { TabStack(tab: .feed) { FeedView() } }
            Tab("Search", systemImage: "magnifyingglass", value: AppTab.search) {
                TabStack(tab: .search) { SearchView() }
            }
            Tab("Library", systemImage: "books.vertical", value: AppTab.library) {
                TabStack(tab: .library) { LibraryView() }
            }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                TabStack(tab: .settings) { SettingsView() }
            }
        }
        .sheet(isPresented: $player.isExpanded) { PlayerScreen() }
        .alert("Library could not be opened", isPresented: $storageFailed) {
        } message: {
            Text("Your data was not changed. Anything you do now will be lost when you close the app.")
        }
    }
}

private struct TabStack<Content: View>: View {
    let tab: AppTab
    @ViewBuilder let content: Content
    @Environment(Router.self) private var router
    @Environment(PlayerController.self) private var player

    var body: some View {
        NavigationStack(path: Binding { router.paths[tab] ?? [] } set: { router.paths[tab] = $0 }) {
            content.navigationDestination(for: Route.self) { route in
                switch route {
                case .channel(let channel): ChannelView(channel: channel)
                case .playlist(let playlist): PlaylistView(playlist: playlist)
                case .localPlaylist(let playlist): LocalPlaylistView(playlist: playlist)
                case .subscriptions: SubscriptionsView()
                case .history: HistoryView()
                case .downloads: DownloadsView()
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if player.current != nil { MiniPlayer() }
        }
    }
}
