// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import AVFoundation
import Observation
import SwiftData

/// Downloads run while the app is open or playing in the background.
// shortcut: iOS suspends the app shortly after leaving it, use a background URLSession if that is not enough
@Observable
final class DownloadManager {
    struct Job: Identifiable {
        let id: String
        let video: Video
        let option: DownloadOption
        var received: Int64 = 0
        var error: String?

        var progress: Double? { option.size.map { min(Double(received) / Double(max($0, 1)), 1) } }
    }

    nonisolated static let folder = URL.documentsDirectory.appending(path: "Downloads", directoryHint: .isDirectory)

    private(set) var jobs: [Job] = []
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private let library: ModelContext

    init(library: ModelContext) { self.library = library }

    static func label(_ option: DownloadOption) -> String {
        option.video.map { "\($0.height ?? 0)p" } ?? String(localized: "Audio only")
    }

    func start(_ video: Video, _ option: DownloadOption) {
        let id = "\(video.id)-\(option.id)"
        guard tasks[id] == nil else { return }
        jobs.removeAll { $0.id == id }
        jobs.append(Job(id: id, video: video, option: option))
        tasks[id] = Task {
            await run(id, video, option)
            if !Task.isCancelled { tasks[id] = nil }
        }
    }

    /// Asks for new addresses first, the old ones may have expired.
    func retry(_ job: Job) {
        guard tasks[job.id] == nil, let position = jobs.firstIndex(where: { $0.id == job.id }) else { return }
        jobs[position].error = nil
        jobs[position].received = 0
        tasks[job.id] = Task {
            let options = (try? await YouTube.shared.streams(job.video.id))?.downloadOptions
            if !Task.isCancelled { await run(job.id, job.video, options?.first { $0.id == job.option.id } ?? job.option) }
            if !Task.isCancelled { tasks[job.id] = nil }
        }
    }

    func cancel(_ id: String) {
        // Removed right away, so the same download can be started again
        tasks.removeValue(forKey: id)?.cancel()
        jobs.removeAll { $0.id == id }
    }

    func delete(_ file: DownloadedFile) {
        try? FileManager.default.removeItem(at: file.url)
        library.delete(file)
        try? library.save()
    }

    /// Files can be deleted in the Files app as well.
    func removeMissing() {
        for file in (try? library.fetch(FetchDescriptor<DownloadedFile>())) ?? []
        where !FileManager.default.fileExists(atPath: file.url.path) {
            library.delete(file)
        }
        try? library.save()
    }

    private func run(_ id: String, _ video: Video, _ option: DownloadOption) async {
        // Gives a download that is almost done the time to finish after leaving the app
        let time = BackgroundTime("download")
        defer { time.end() }
        do {
            let label = Self.label(option)
            let name = DownloadFile.name(title: video.title, videoID: video.id, quality: label, extension: option.fileExtension)
            let size = try await DownloadFile.create(option, at: Self.folder.appending(path: name)) { [weak self] bytes in
                Task { @MainActor in self?.advance(id, by: bytes) }
            }
            library.insert(DownloadedFile(fileName: name, video: video, quality: label, isAudio: option.video == nil, size: size))
            try library.save()
            jobs.removeAll { $0.id == id }
        } catch {
            guard !Task.isCancelled, let position = jobs.firstIndex(where: { $0.id == id }) else { return }
            jobs[position].error = error.localizedDescription
        }
    }

    private func advance(_ id: String, by bytes: Int64) {
        if let position = jobs.firstIndex(where: { $0.id == id }) { jobs[position].received += bytes }
    }
}

nonisolated enum DownloadFile {
    /// YouTube slows whole-file requests down to about 30 KB/s, but not ranges up to 10 MB.
    static let chunkSize: Int64 = 9 << 20

    static func ranges(of total: Int64) -> [ClosedRange<Int64>] {
        stride(from: 0, to: total, by: Int64.Stride(chunkSize)).map { $0...min($0 + chunkSize, total) - 1 }
    }

    static func name(title: String, videoID: String, quality: String, extension suffix: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        let clean = title.components(separatedBy: forbidden).joined(separator: " ")
            .split(separator: " ").joined(separator: " ")
        // File names are limited to 255 bytes and a character can take many
        var short = String(clean.prefix(80))
        while short.utf8.count > 180 { short.removeLast() }
        while short.hasPrefix(".") { short.removeFirst() }
        return "\(short.isEmpty ? "video" : short) [\(videoID)] \(quality).\(suffix)"
    }

    /// - Returns: size of the finished file
    @concurrent
    static func create(
        _ option: DownloadOption, at destination: URL, progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> Int64 {
        let files = FileManager.default
        let work = files.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }
        try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)

        let audio = work.appending(path: "audio.m4a")
        try await fetch(option.audio, to: audio, progress: progress)
        var video: URL?
        if let format = option.video {
            let file = work.appending(path: "video.mp4")
            try await fetch(format, to: file, progress: progress)
            video = file
        }

        let finished = work.appending(path: "finished.\(option.fileExtension)")
        try await mux(video: video, audio: audio, to: finished)
        try Task.checkCancellation()
        try? files.removeItem(at: destination)
        try files.moveItem(at: finished, to: destination)

        // Downloads can be fetched again, so they should not fill the user's iCloud backup
        var destination = destination
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? destination.setResourceValues(values)
        return Int64(try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
    }

    private static func fetch(
        _ format: StreamFormat, to file: URL, progress: @Sendable (Int64) -> Void
    ) async throws {
        guard let total = format.contentLength, total > 0 else { throw YouTubeError.badResponse }
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        for range in ranges(of: total) {
            let data = try await chunk(format.url, range)
            try handle.write(contentsOf: data)
            progress(Int64(data.count))
        }
    }

    private static func chunk(_ url: URL, _ range: ClosedRange<Int64>) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
        for attempt in 1... {
            do {
                let (data, response) = try await YouTube.shared.session.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard code == 206 else { throw YouTubeError.http(code) }
                guard data.count == range.count else { throw YouTubeError.badResponse }
                return data
            } catch {
                // Connections break when the app gets suspended or the network changes
                if error.isCancellation || attempt == 4 { throw error }
                try await Task.sleep(for: .seconds(attempt * 2))
            }
        }
        throw YouTubeError.badResponse
    }

    /// Puts both tracks into one file without re-encoding. Audio alone is rewritten as well, since
    /// players show a wrong duration for YouTube's fragmented files.
    static func mux(video: URL?, audio: URL, to output: URL) async throws {
        let composition = AVMutableComposition()
        for (file, type) in [(video, AVMediaType.video), (audio, .audio)] {
            guard let file else { continue }
            let asset = AVURLAsset(url: file)
            guard let source = try await asset.loadTracks(withMediaType: type).first,
                  let track = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw YouTubeError.badResponse }
            let (range, transform) = try await source.load(.timeRange, .preferredTransform)
            try track.insertTimeRange(range, of: source, at: .zero)
            track.preferredTransform = transform
        }
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)
        else { throw YouTubeError.badResponse }
        try await export.export(to: output, as: video == nil ? .m4a : .mp4)
    }
}
