// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftData
import SwiftUI

struct LibraryView: View {
    @Environment(\.modelContext) private var library
    @Query(sort: \LocalPlaylist.createdAt, order: .reverse) private var playlists: [LocalPlaylist]
    @State private var deleting: LocalPlaylist?
    @State private var isCreating = false
    @State private var name = ""

    var body: some View {
        List {
            Section {
                NavigationLink(value: Route.subscriptions) { Label("Subscriptions", systemImage: "person.2") }
                NavigationLink(value: Route.history) { Label("History", systemImage: "clock") }
                NavigationLink(value: Route.downloads) { Label("Downloads", systemImage: "arrow.down.circle") }
            }
            Section("Playlists") {
                ForEach(playlists) { playlist in
                    NavigationLink(value: Route.localPlaylist(playlist)) {
                        LabeledContent(playlist.name, value: playlist.entries.count.formatted())
                    }
                    .swipeActions {
                        Button("Delete", systemImage: "trash") { deleting = playlist }.tint(.red)
                    }
                }
                Button("New playlist", systemImage: "plus") { name = ""; isCreating = true }
            }
        }
        .navigationTitle("Library")
        .alert("New playlist", isPresented: $isCreating) {
            TextField("Name", text: $name)
            Button("Create") {
                let name = name.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { library.insert(LocalPlaylist(name: name)) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            "Delete this playlist?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } },
            titleVisibility: .visible, presenting: deleting
        ) { playlist in
            Button("Delete", role: .destructive) { library.delete(playlist) }
        } message: { Text($0.name) }
    }
}

struct SubscriptionsView: View {
    @Environment(\.modelContext) private var library
    @Query private var subscriptions: [Subscription]
    @State private var filter = ""

    private var shown: [Subscription] {
        subscriptions
            .filter { filter.isEmpty || $0.name.localizedStandardContains(filter) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        List {
            ForEach(shown) { subscription in
                NavigationLink(value: Route.channel(subscription.channel)) { ChannelRow(channel: subscription.channel) }
                    .swipeActions {
                        Button("Unsubscribe", role: .destructive) { library.delete(subscription) }
                    }
            }
        }
        .listStyle(.plain)
        .overlay {
            if subscriptions.isEmpty { ContentUnavailableView("No subscriptions yet", systemImage: "person.2") }
        }
        .searchable(text: $filter)
        .navigationTitle("Subscriptions")
    }
}

struct HistoryView: View {
    @Environment(\.modelContext) private var library
    @Query(sort: \HistoryEntry.watchedAt, order: .reverse) private var entries: [HistoryEntry]
    @State private var filter = ""
    @State private var isClearing = false

    var body: some View {
        let shown = filter.isEmpty ? entries : entries.filter {
            $0.title.localizedStandardContains(filter) || $0.channelName.localizedStandardContains(filter)
        }
        List {
            ForEach(shown) { entry in
                VideoRow(video: entry.video, subtitle: entry.watchedAt.formatted(.relative(presentation: .named)))
                    .swipeActions { Button("Delete", role: .destructive) { library.delete(entry) } }
            }
        }
        .listStyle(.plain)
        .overlay {
            if entries.isEmpty { ContentUnavailableView("Nothing watched yet", systemImage: "clock") }
        }
        .searchable(text: $filter)
        .navigationTitle("History")
        .toolbar {
            Button("Clear", role: .destructive) { isClearing = true }.disabled(entries.isEmpty)
        }
        .confirmationDialog("Clear the whole watch history?", isPresented: $isClearing, titleVisibility: .visible) {
            Button("Clear", role: .destructive) {
                try? library.delete(model: HistoryEntry.self)
                ImageStore.shared.clear()
                try? library.save()
            }
        }
    }
}

struct DownloadsView: View {
    @Environment(DownloadManager.self) private var downloads
    @Environment(PlayerController.self) private var player
    @Query(sort: \DownloadedFile.addedAt, order: .reverse) private var files: [DownloadedFile]

    var body: some View {
        List {
            if !downloads.jobs.isEmpty {
                Section("In progress") {
                    ForEach(downloads.jobs) { JobRow(job: $0) }
                }
            }
            ForEach(files) { file in
                VideoRow(
                    video: file.video,
                    subtitle: "\(file.quality) • \(file.size.formatted(.byteCount(style: .file)))"
                ) { player.play(file.video, audioOnly: file.isAudio) }
                    .swipeActions {
                        Button("Delete", role: .destructive) { downloads.delete(file) }
                        ShareLink(item: file.url)
                    }
            }
        }
        .listStyle(.plain)
        .overlay {
            if files.isEmpty, downloads.jobs.isEmpty {
                ContentUnavailableView("No downloads", systemImage: "arrow.down.circle",
                                       description: Text("Finished downloads are also in the Files app."))
            }
        }
        .navigationTitle("Downloads")
        .onAppear { downloads.removeMissing() }
    }
}

private struct JobRow: View {
    let job: DownloadManager.Job
    @Environment(DownloadManager.self) private var downloads

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                Text(job.video.title).font(.subheadline).lineLimit(1)
                if let error = job.error {
                    Text(error).font(.caption).foregroundStyle(.red)
                } else {
                    ProgressView(value: job.progress)
                }
            }
            if job.error != nil {
                Button("Try again", systemImage: "arrow.clockwise") { downloads.retry(job) }
            }
            Button("Cancel", systemImage: "xmark.circle.fill") { downloads.cancel(job.id) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
    }
}

struct DownloadOptionsView: View {
    let video: Video
    @Environment(DownloadManager.self) private var downloads
    @Environment(\.dismiss) private var dismiss
    @State private var options: [DownloadOption]?
    @State private var resolved: Video?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List(options ?? []) { option in
                Button {
                    downloads.start(resolved ?? video, option)
                    dismiss()
                } label: {
                    LabeledContent {
                        Text(option.size?.formatted(.byteCount(style: .file)) ?? "")
                    } label: {
                        Label(DownloadManager.label(option), systemImage: option.video == nil ? "headphones" : "film")
                    }
                }
                .foregroundStyle(.primary)
            }
            .overlay {
                if let error {
                    ContentUnavailableView("Download not possible", systemImage: "exclamationmark.triangle", description: Text(error))
                } else if options == nil {
                    ProgressView()
                }
            }
            .navigationTitle("Download")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .task {
            do {
                let stream = try await YouTube.shared.streams(video.id)
                resolved = video.filled(from: stream)
                options = stream.downloadOptions
                if options?.isEmpty == true { error = YouTubeError.unavailable(nil).localizedDescription }
            } catch {
                if !error.isCancellation { self.error = error.localizedDescription }
            }
        }
    }
}
