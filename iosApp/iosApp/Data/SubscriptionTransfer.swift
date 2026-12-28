// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UniformTypeIdentifiers

/// The subscription format of the Android app and NewPipe, so either app can read the other's file.
nonisolated struct SubscriptionTransfer: Codable, Sendable {
    struct Entry: Codable, Sendable {
        var serviceID: Int
        var url: String
        var name: String

        enum CodingKeys: String, CodingKey { case serviceID = "service_id", url, name }
    }

    var appVersion: String?
    var appVersionInt: Int?
    var subscriptions: [Entry]

    enum CodingKeys: String, CodingKey {
        case appVersion = "app_version", appVersionInt = "app_version_int", subscriptions
    }

    init(channels: [Channel]) {
        // The Android version this format was taken from
        appVersion = "0.29.5"
        appVersionInt = 1019
        subscriptions = channels.map { Entry(serviceID: 0, url: $0.link, name: $0.name) }
    }

    init(data: Data) throws { self = try JSONDecoder().decode(Self.self, from: data) }

    /// YouTube channels only (service 0), the app has no other services.
    var channels: [Channel] {
        subscriptions.compactMap { entry in
            guard entry.serviceID == 0, case .channel(let id) = YouTubeLink(entry.url) else { return nil }
            return Channel(id: id, name: entry.name)
        }
    }
}

nonisolated struct SubscriptionFile: FileDocument {
    static let readableContentTypes = [UTType.json]
    let data: Data

    init(_ transfer: SubscriptionTransfer) throws { data = try JSONEncoder().encode(transfer) }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
