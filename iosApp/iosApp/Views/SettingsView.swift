// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.modelContext) private var library
    @Query private var subscriptions: [Subscription]
    @AppStorage(Prefs.maxHeight) private var maxHeight = 0
    @AppStorage(Prefs.maxHeightMobile) private var maxHeightMobile = 720
    @AppStorage(Prefs.autoPiP) private var autoPiP = true
    @AppStorage(Prefs.watchHistory) private var watchHistory = true
    @AppStorage(Prefs.searchHistory) private var searchHistory = true
    @State private var isImporting = false
    @State private var export: SubscriptionFile?
    @State private var isClearingSearch = false
    @State private var message: String?

    var body: some View {
        Form {
            Section("Player") {
                QualityPicker(title: "Maximum quality on Wi-Fi", height: $maxHeight)
                QualityPicker(title: "Maximum quality on mobile data", height: $maxHeightMobile)
                Toggle("Picture in picture when leaving the app", isOn: $autoPiP)
            }
            Section {
                Toggle("Save watch history", isOn: $watchHistory)
                Toggle("Save search history", isOn: $searchHistory)
                Button("Clear search history", role: .destructive) { isClearingSearch = true }
            } header: {
                Text("Privacy")
            } footer: {
                Text("Stored only on this device and in its backups.")
            }
            Section {
                Button("Import subscriptions", systemImage: "square.and.arrow.down") { isImporting = true }
                Button("Export subscriptions", systemImage: "square.and.arrow.up") {
                    do {
                        export = try SubscriptionFile(SubscriptionTransfer(channels: subscriptions.map(\.channel)))
                    } catch {
                        message = error.localizedDescription
                    }
                }
                .disabled(subscriptions.isEmpty)
            } header: {
                Text("Subscriptions")
            } footer: {
                Text("Uses the same file as umttube for Android and NewPipe.")
            }
            Section("About") {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                if let source = URL(string: "https://github.com/umutlab/umttube") { Link("Source code", destination: source) }
                if let newPipe = URL(string: "https://github.com/TeamNewPipe/NewPipe") {
                    Link("Based on NewPipe", destination: newPipe)
                }
                if let license = URL(string: "https://www.gnu.org/licenses/gpl-3.0.html") {
                    Link("License: GPL 3.0 or later", destination: license)
                }
            }
        }
        .navigationTitle("Settings")
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
            do { try importFile(result.get()) } catch { message = error.localizedDescription }
        }
        .fileExporter(
            isPresented: Binding { export != nil } set: { if !$0 { export = nil } },
            document: export, contentType: .json, defaultFilename: "umttube_subscriptions"
        ) { result in
            if case .failure(let error) = result { message = error.localizedDescription }
        }
        .confirmationDialog("Clear the search history?", isPresented: $isClearingSearch, titleVisibility: .visible) {
            Button("Clear", role: .destructive) {
                try? library.delete(model: SearchEntry.self)
                ImageStore.shared.clear()
                try? library.save()
            }
        }
        .alert("Subscriptions", isPresented: Binding { message != nil } set: { if !$0 { message = nil } }) {
        } message: {
            Text(message ?? "")
        }
    }

    private func importFile(_ url: URL) throws {
        // Files outside the app's own folder need this permission
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Thousands of subscriptions fit into this, anything larger is a different file
        guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 < 5 << 20 else {
            throw CocoaError(.fileReadTooLarge)
        }
        let transfer = try SubscriptionTransfer(data: Data(contentsOf: url))
        var known = Set(subscriptions.map(\.channelID))
        let new = transfer.channels.filter { known.insert($0.id).inserted }
        for channel in new { library.insert(Subscription(channelID: channel.id, name: channel.name)) }
        try library.save()
        let skipped = transfer.subscriptions.count - transfer.channels.count
        message = String(localized: "\(new.count) channels imported, \(skipped) not supported.")
    }
}

private struct QualityPicker: View {
    let title: LocalizedStringKey
    @Binding var height: Int

    var body: some View {
        Picker(title, selection: $height) {
            Text("Automatic").tag(0)
            ForEach([2160, 1440, 1080, 720, 480, 360, 240], id: \.self) { Text(verbatim: "\($0)p").tag($0) }
        }
    }
}
