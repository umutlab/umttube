// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftData
import SwiftUI

struct ChannelView: View {
    @Environment(\.modelContext) private var library
    @State private var channel: Channel
    @State private var about = ""
    @State private var tab = YouTube.ChannelTab.videos
    @State private var pager: Pager<Item>?

    init(channel: Channel) {
        _channel = State(initialValue: channel)
    }

    var body: some View {
        List {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    Avatar(url: channel.avatar, name: channel.name, size: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(channel.name).font(.title3.weight(.semibold))
                        Text(channel.details).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if !about.isEmpty { Text(about).font(.footnote).foregroundStyle(.secondary).lineLimit(3) }
                SubscribeButton(channel: channel)
            }
            .listRowSeparator(.hidden)

            Picker("Content", selection: $tab) {
                Text("Videos").tag(YouTube.ChannelTab.videos)
                Text("Live").tag(YouTube.ChannelTab.live)
                Text("Playlists").tag(YouTube.ChannelTab.playlists)
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)

            if let pager {
                ForEach(pager.items) { ItemRow(item: $0) }
                PagerFooter(pager: pager)
            }
        }
        .listStyle(.plain)
        .navigationTitle(channel.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let url = URL(string: channel.link) { ShareLink(item: url) }
        }
        .onAppear { if pager == nil { load() } }
        .onChange(of: tab) { load() }
    }

    private func load() {
        let id = channel.id
        let tab = tab
        pager = Pager { token in
            if let token { return try await YouTube.shared.moreBrowse(token, owner: channel) }
            let page = try await YouTube.shared.channel(id, tab: tab)
            channel = page.channel
            about = page.description
            // Imported subscriptions come without an avatar and names change
            if let subscription = library.subscription(id) {
                subscription.name = page.channel.name
                subscription.avatar = page.channel.avatar
            }
            return page.items
        }
    }
}

struct SubscribeButton: View {
    let channel: Channel
    @Environment(\.modelContext) private var library
    @Query private var matches: [Subscription]

    init(channel: Channel) {
        self.channel = channel
        let id = channel.id
        _matches = Query(filter: #Predicate { $0.channelID == id })
    }

    var body: some View {
        if matches.isEmpty {
            Button("Subscribe", systemImage: "plus") { library.toggleSubscription(channel) }
                .buttonStyle(.borderedProminent)
                .disabled(channel.name.isEmpty)
        } else {
            Button("Subscribed", systemImage: "checkmark") { library.toggleSubscription(channel) }
                .buttonStyle(.bordered)
        }
    }
}
