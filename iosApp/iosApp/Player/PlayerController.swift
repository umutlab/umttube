// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import AVKit
import MediaPlayer
import Observation
import SwiftData

/// Owns the only player of the app: queue, streams, background audio, picture in picture and the
/// lock screen controls.
@Observable
final class PlayerController: NSObject {
    enum Phase: Equatable { case idle, loading, ready, failed(String) }

    private(set) var queue: [Video] = []
    private(set) var index = 0
    private(set) var phase = Phase.idle {
        didSet { if phase != .loading { loadingTime = nil } }
    }
    private(set) var isPlaying = false
    private(set) var audioOnly = Prefs.bool(Prefs.audioOnly)
    var isExpanded = false

    var current: Video? { queue.indices.contains(index) ? queue[index] : nil }
    var hasNext: Bool { index + 1 < queue.count }

    @ObservationIgnored let player = AVPlayer()
    /// Kept alive here so picture in picture survives closing the player screen.
    @ObservationIgnored let viewController = AVPlayerViewController()
    @ObservationIgnored private let library: ModelContext
    @ObservationIgnored private let artworkView = UIImageView()
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var itemObservation: NSKeyValueObservation?
    /// Where the video should start, until it has loaded.
    @ObservationIgnored private var pendingStart: Double?
    /// Without this, a locked phone may suspend the app between two videos.
    @ObservationIgnored private var loadingTime: BackgroundTime? { didSet { oldValue?.end() } }
    @ObservationIgnored private var lastRecovery = Date.distantPast
    @ObservationIgnored private var artwork: (videoID: String, image: MPMediaItemArtwork)?

    init(library: ModelContext) {
        self.library = library
        super.init()

        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        viewController.player = player
        viewController.updatesNowPlayingInfoCenter = false
        viewController.allowsPictureInPicturePlayback = true
        viewController.delegate = self
        if let overlay = viewController.contentOverlayView {
            artworkView.contentMode = .scaleAspectFit
            artworkView.frame = overlay.bounds
            artworkView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            overlay.addSubview(artworkView)
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        observePlayer()
        registerRemoteCommands()
    }

    // MARK: Queue

    func play(_ video: Video, audioOnly: Bool? = nil) { play([video], audioOnly: audioOnly) }

    func play(_ videos: [Video], at start: Int = 0, audioOnly: Bool? = nil) {
        guard videos.indices.contains(start) else { return }
        saveProgress()
        if let audioOnly { self.audioOnly = audioOnly }
        isExpanded = true
        if videos.count == 1, videos[start].id == current?.id, phase == .ready, audioOnly == nil {
            player.play()
            return
        }
        queue = videos
        index = start
        startCurrent()
    }

    func enqueue(_ video: Video, next: Bool) {
        guard current != nil else { return play(video) }
        queue.insert(video, at: next ? index + 1 : queue.count)
        updateRemoteCommands()
    }

    func jump(to position: Int) {
        guard queue.indices.contains(position) else { return }
        saveProgress()
        index = position
        startCurrent()
    }

    func skipForward() { jump(to: index + 1) }

    func skipBack() {
        // Like every music player: go to the start first, then to the previous entry
        if player.currentTime().seconds > 5 || index == 0 { seek(to: 0) } else { jump(to: index - 1) }
    }

    func removeFromQueue(_ offsets: IndexSet) {
        // The current entry stays: removing it would leave the player without a video
        for offset in offsets.sorted(by: >) where offset != index && queue.indices.contains(offset) {
            queue.remove(at: offset)
            if offset < index { index -= 1 }
        }
        updateRemoteCommands()
    }

    func moveInQueue(from offsets: IndexSet, to destination: Int) {
        let moved = QueueOrder.move(count: queue.count, from: offsets, to: destination)
        queue = moved.map { queue[$0] }
        index = moved.firstIndex(of: index) ?? index
        updateRemoteCommands()
    }

    /// Fills in what was not known yet when a video was opened by its link.
    func updateCurrent(_ video: Video) {
        guard current?.id == video.id else { return }
        queue[index] = video
        if let entry = library.history(video.id) {
            entry.title = video.title
            entry.channelName = video.channelName
            entry.channelID = video.channelID
        }
        updateNowPlaying()
    }

    func stop() {
        saveProgress()
        pendingStart = nil
        loadTask?.cancel()
        itemObservation = nil
        player.replaceCurrentItem(with: nil)
        queue = []
        index = 0
        phase = .idle
        isExpanded = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func togglePlayback() {
        if case .failed = phase { return retry() }
        isPlaying ? player.pause() : player.play()
    }

    func retry() { load(from: position) }

    func setAudioOnly(_ value: Bool) {
        guard value != audioOnly else { return }
        audioOnly = value
        if current != nil { load(from: position) }
    }

    // MARK: Loading

    private var position: Double? {
        if let pendingStart { return pendingStart }
        let seconds = player.currentTime().seconds
        return player.currentItem != nil && seconds.isFinite && seconds > 1 ? seconds : nil
    }

    private func startCurrent() {
        guard let video = current else { return }
        player.replaceCurrentItem(with: nil)
        pendingStart = nil
        lastRecovery = .distantPast
        let saved = Prefs.bool(Prefs.watchHistory) ? library.history(video.id)?.position : nil
        if Prefs.bool(Prefs.watchHistory) { library.recordWatch(video) }
        load(from: saved)
    }

    private func load(from start: Double?) {
        guard let video = current else { return }
        loadTask?.cancel()
        pendingStart = start
        phase = .loading
        loadingTime = BackgroundTime("load video")
        updateNowPlaying()
        updateRemoteCommands()
        loadTask = Task {
            do {
                let source = try await source(for: video)
                try Task.checkCancellation()
                try AVAudioSession.sharedInstance().setActive(true)
                showArtwork(for: source.hasVideo ? nil : video)
                let item = AVPlayerItem(url: source.url)
                item.preferredMaximumResolution = Self.resolution(Prefs.int(Prefs.maxHeight))
                item.preferredMaximumResolutionForExpensiveNetworks = Self.resolution(Prefs.int(Prefs.maxHeightMobile))
                if audioOnly, source.hasVideo {
                    // No separate audio available, so at least keep the unwanted video small
                    item.preferredMaximumResolution = Self.resolution(144)
                }
                install(item, startingAt: start)
            } catch {
                guard !error.isCancellation, !Task.isCancelled else { return }
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func source(for video: Video) async throws -> (url: URL, hasVideo: Bool) {
        let files = library.downloads(of: video.id).filter { FileManager.default.fileExists(atPath: $0.url.path) }
        if let file = files.first(where: { $0.isAudio == audioOnly }) ?? files.first {
            return (file.url, !file.isAudio)
        }
        let stream = try await YouTube.shared.streams(video.id)
        guard let hls = stream.hls else { throw YouTubeError.unavailable(nil) }
        if audioOnly, let audio = try? await YouTube.shared.audioRendition(of: hls) { return (audio, false) }
        return (hls, true)
    }

    private func install(_ item: AVPlayerItem, startingAt start: Double?) {
        viewController.canStartPictureInPictureAutomaticallyFromInline = Prefs.bool(Prefs.autoPiP)
        if let start, start > 5 {
            item.seek(to: CMTime(seconds: start, preferredTimescale: 600), completionHandler: nil)
        }
        itemObservation = item.observe(\.status) { @Sendable [weak self] item, _ in
            let status = item.status
            let message = item.error?.localizedDescription
            let id = ObjectIdentifier(item)
            Task { @MainActor in self?.statusChanged(status, message, of: id) }
        }
        player.replaceCurrentItem(with: item)
        player.play()
    }

    private static func resolution(_ height: Int) -> CGSize {
        // Portrait videos count too, so allow the long side in both directions
        height == 0 ? .zero : CGSize(width: height * 16 / 9, height: height)
    }

    private func isCurrent(_ id: ObjectIdentifier?) -> Bool {
        id != nil && player.currentItem.map(ObjectIdentifier.init) == id
    }

    private func statusChanged(_ status: AVPlayerItem.Status, _ message: String?, of id: ObjectIdentifier) {
        guard isCurrent(id) else { return }
        switch status {
        case .readyToPlay:
            pendingStart = nil
            phase = .ready
            updateNowPlaying()
        case .failed:
            recover(message)
        default:
            break
        }
    }

    /// Stream addresses expire after some hours, for example while paused over night.
    private func recover(_ message: String?) {
        guard Date.now.timeIntervalSince(lastRecovery) > 60 else {
            phase = .failed(message ?? YouTubeError.badResponse.localizedDescription)
            return
        }
        lastRecovery = .now
        load(from: position)
    }

    // MARK: Observation

    private func observePlayer() {
        observations.append(player.observe(\.timeControlStatus) { @Sendable [weak self] _, _ in
            Task { @MainActor in self?.playbackChanged() }
        })
        player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 10, preferredTimescale: 1), queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.saveProgress() }
        }
        observe(AVPlayerItem.didPlayToEndTimeNotification) { controller, item, _, _ in
            if controller.isCurrent(item) { controller.finished() }
        }
        observe(AVPlayerItem.failedToPlayToEndTimeNotification) { controller, item, _, _ in
            if controller.isCurrent(item) { controller.recover(nil) }
        }
        observe(AVAudioSession.interruptionNotification) { controller, _, type, options in
            // The system pauses by itself, only resuming is left to the app
            if type == AVAudioSession.InterruptionType.ended.rawValue,
               AVAudioSession.InterruptionOptions(rawValue: options ?? 0).contains(.shouldResume) {
                controller.player.play()
            }
        }
        observe(UIApplication.didEnterBackgroundNotification) { controller, _, _, _ in controller.saveProgress() }
    }

    private func observe(
        _ name: Notification.Name,
        _ handler: @escaping @MainActor @Sendable (PlayerController, ObjectIdentifier?, UInt?, UInt?) -> Void
    ) {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            let object = (note.object as? AVPlayerItem).map(ObjectIdentifier.init)
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            MainActor.assumeIsolated {
                if let self { handler(self, object, type, options) }
            }
        }
    }

    private func playbackChanged() {
        isPlaying = player.timeControlStatus != .paused
        if !isPlaying { saveProgress() }
        updateNowPlaying()
    }

    private func finished() {
        if let id = current?.id, Prefs.bool(Prefs.watchHistory) {
            library.history(id)?.position = 0
            try? library.save()
        }
        if hasNext {
            index += 1
            startCurrent()
        } else {
            // Otherwise play would do nothing at the end
            seek(to: 0)
        }
    }

    private func saveProgress() {
        guard phase == .ready, let video = current, Prefs.bool(Prefs.watchHistory),
              let length = player.currentItem?.duration.seconds, length.isFinite, let position else { return }
        // The last seconds are credits, start over next time
        library.history(video.id)?.position = position < length - 15 ? position : 0
        try? library.save()
    }

    // MARK: Lock screen

    private func registerRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        on(center.playCommand) { $0.player.play() }
        on(center.pauseCommand) { $0.player.pause() }
        on(center.togglePlayPauseCommand) { $0.togglePlayback() }
        on(center.nextTrackCommand) { $0.skipForward() }
        on(center.previousTrackCommand) { $0.skipBack() }
        center.changePlaybackPositionCommand.addTarget { @Sendable [weak self] event in
            guard let time = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in self?.seek(to: time) }
            return .success
        }
    }

    private func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor @Sendable (PlayerController) -> Void) {
        command.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in if let self { action(self) } }
            return .success
        }
    }

    private func updateRemoteCommands() {
        MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled = hasNext
    }

    private func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600)) { @Sendable [weak self] _ in
            Task { @MainActor in self?.updateNowPlaying() }
        }
    }

    private func updateNowPlaying() {
        guard let video = current else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: video.title,
            MPMediaItemPropertyArtist: video.channelName,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position ?? 0,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(player.rate) : 0,
            MPNowPlayingInfoPropertyIsLiveStream: video.isLive,
        ]
        if let length = player.currentItem?.duration.seconds, length.isFinite {
            info[MPMediaItemPropertyPlaybackDuration] = length
        }
        if let artwork, artwork.videoID == video.id {
            info[MPMediaItemPropertyArtwork] = artwork.image
        } else {
            loadArtwork(video)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtwork(_ video: Video) {
        guard let url = video.largeThumbnail else { return }
        Task {
            guard let image = await ImageStore.shared.image(url), current?.id == video.id,
                  artwork?.videoID != video.id else { return }
            // The system asks for the image on its own queue
            artwork = (video.id, MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image })
            updateNowPlaying()
        }
    }

    private func showArtwork(for video: Video?) {
        artworkView.image = nil
        guard let video, let url = video.largeThumbnail else { return }
        Task {
            let image = await ImageStore.shared.image(url)
            if current?.id == video.id, audioOnly { artworkView.image = image }
        }
    }
}

extension PlayerController: AVPlayerViewControllerDelegate {
    func playerViewController(
        _ playerViewController: AVPlayerViewController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        isExpanded = true
        completionHandler(true)
    }
}

/// Index bookkeeping for reordering, as the playing entry has to be found again afterwards.
nonisolated enum QueueOrder {
    static func move(count: Int, from offsets: IndexSet, to destination: Int) -> [Int] {
        let moved = offsets.filter { $0 < count }
        var rest = (0..<count).filter { !offsets.contains($0) }
        let target = min(max(destination - moved.count { $0 < destination }, 0), rest.count)
        rest.insert(contentsOf: moved, at: target)
        return rest
    }
}
