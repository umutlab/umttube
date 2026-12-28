// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import ImageIO
import SwiftUI

/// Decodes images off the main thread at the size they are shown, which AsyncImage does not do.
nonisolated final class ImageStore: Sendable {
    static let shared = ImageStore()

    // NSCache is documented to be thread-safe
    private nonisolated(unsafe) let cache = NSCache<NSURL, UIImage>()
    private let session: URLSession

    private init() {
        cache.totalCostLimit = 64 << 20
        let configuration = URLSessionConfiguration.default
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.urlCache = URLCache(
            memoryCapacity: 0, diskCapacity: 200 << 20,
            directory: URL.cachesDirectory.appending(path: "images")
        )
        session = URLSession(configuration: configuration)
    }

    func cached(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    /// Thumbnail addresses contain video ids, so they go together with the history.
    func clear() {
        cache.removeAllObjects()
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    @concurrent
    func image(_ url: URL) async -> UIImage? {
        if let image = cached(url) { return image }
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, !Task.isCancelled,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 640,
        ]
        guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: decoded)
        cache.setObject(image, forKey: url as NSURL, cost: decoded.bytesPerRow * decoded.height)
        return image
    }
}

struct RemoteImage: View {
    let url: URL?
    @State private var loaded: (url: URL, image: UIImage)?

    var body: some View {
        // Using the cache right away avoids a flash of the placeholder while scrolling back
        let image = url.flatMap { url in loaded?.url == url ? loaded?.image : ImageStore.shared.cached(url) }
        Rectangle()
            .fill(.quaternary)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .clipped()
            .accessibilityHidden(true)
            .task(id: url) {
                guard let url, image == nil, let new = await ImageStore.shared.image(url) else { return }
                loaded = (url, new)
            }
    }
}
