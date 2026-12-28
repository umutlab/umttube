// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftData
import SwiftUI

@main
struct UmttubeApp: App {
    private let container: ModelContainer
    private let storageFailed: Bool
    @State private var player: PlayerController
    @State private var downloads: DownloadManager
    @State private var feed = Feed()
    @State private var router = Router()

    init() {
        Prefs.register()
        let schema = Schema([
            Subscription.self, HistoryEntry.self, SearchEntry.self, LocalPlaylist.self, DownloadedFile.self,
        ])
        do {
            container = try ModelContainer(for: schema)
            storageFailed = false
        } catch {
            // Never delete the library because it cannot be read: a later version may be able to
            do {
                container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            } catch {
                fatalError("No storage available: \(error)")
            }
            storageFailed = true
        }
        _player = State(initialValue: PlayerController(library: container.mainContext))
        _downloads = State(initialValue: DownloadManager(library: container.mainContext))
    }

    var body: some Scene {
        WindowGroup {
            RootView(storageFailed: storageFailed)
        }
        .environment(player)
        .environment(downloads)
        .environment(feed)
        .environment(router)
        .modelContainer(container)
    }
}
