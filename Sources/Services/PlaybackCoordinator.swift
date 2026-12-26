import AVFoundation
import MediaPlayer
import Observation
import UIKit

@MainActor
@Observable
final class PlaybackCoordinator {
    private static let bufferingMessage = "Playback is buffering. It will resume when data is available."

    let player = AVPlayer()
    private(set) var currentItem: MediaLibraryRecord?
    private(set) var isPlaying = false
    private(set) var elapsedSeconds: Double = 0
    private(set) var durationSeconds: Double = 0
    private(set) var errorMessage: String?
    private(set) var videoAudioTrackTitles: [String] = []
    private(set) var videoSubtitleTrackTitles: [String] = []
    private(set) var externalSubtitleCues: [ExternalSubtitleCue] = []
    private(set) var externalSubtitleDelaySeconds: Double = 0
    @ObservationIgnored private var remoteSession: JellyfinPlaybackSession?
    @ObservationIgnored private var remoteProvider: JellyfinProvider?
    @ObservationIgnored private var remoteQueue: [JellyfinLibraryEntry] = []
    @ObservationIgnored private var lastRemoteProgressReport = Date.distantPast
    @ObservationIgnored private var remoteQueueRequestID = UUID()
    private var queue: [MediaLibraryRecord] = []
    private var queueIndex = 0
    @ObservationIgnored private var notificationTokens: [NSObjectProtocol] = []
    @ObservationIgnored private var shouldResumeAfterInterruption = false
    @ObservationIgnored private var videoAudioGroup: AVMediaSelectionGroup?
    @ObservationIgnored private var videoSubtitleGroup: AVMediaSelectionGroup?
    @ObservationIgnored private var videoAudioOptions: [AVMediaSelectionOption] = []
    @ObservationIgnored private var videoSubtitleOptions: [AVMediaSelectionOption] = []

    var currentQueueIndex: Int { queueIndex }
    var upcomingItems: [MediaLibraryRecord] {
        guard queueIndex + 1 < queue.count else { return [] }
        return Array(queue.dropFirst(queueIndex + 1))
    }
    var externalSubtitleText: String? {
        guard currentItem?.kind == .video else { return nil }
        return ExternalSubtitleTrack.text(
            at: elapsedSeconds,
            delaySeconds: externalSubtitleDelaySeconds,
            in: externalSubtitleCues
        )
    }

    init() {
        configureRemoteCommands()
        let center = NotificationCenter.default
        notificationTokens.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] notification in
            guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let shouldResume = (notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt)
                .map { AVAudioSession.InterruptionOptions(rawValue: $0).contains(.shouldResume) } ?? false
            Task { @MainActor [weak self] in
                guard let self else { return }
                if type == .began {
                    self.shouldResumeAfterInterruption = self.isPlaying
                    self.player.pause(); self.isPlaying = false
                }
                else if shouldResume, self.currentItem != nil, self.shouldResumeAfterInterruption {
                    self.player.play(); self.isPlaying = true
                }
                self.shouldResumeAfterInterruption = false
            }
        })
        notificationTokens.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] notification in
            guard let reasonRaw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: reasonRaw) == .oldDeviceUnavailable else { return }
            Task { @MainActor [weak self] in
                guard let self, self.currentItem != nil else { return }
                self.shouldResumeAfterInterruption = false
                guard self.isPlaying else { return }
                self.player.pause(); self.isPlaying = false
            }
        })
        notificationTokens.append(center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.advanceAfterCompletion() }
        })
        notificationTokens.append(center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: nil, queue: .main) { [weak self] notification in
            guard let failedItem = notification.object as? AVPlayerItem else { return }
            let failedItemID = ObjectIdentifier(failedItem)
            let message = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError)?.localizedDescription
                ?? "The media could not be decoded or streamed."
            Task { @MainActor [weak self] in self?.handlePlaybackFailure(itemID: failedItemID, message: message) }
        })
        notificationTokens.append(center.addObserver(forName: .AVPlayerItemPlaybackStalled, object: nil, queue: .main) { [weak self] notification in
            guard let stalledItem = notification.object as? AVPlayerItem else { return }
            let stalledItemID = ObjectIdentifier(stalledItem)
            Task { @MainActor [weak self] in self?.handlePlaybackStall(itemID: stalledItemID) }
        })
    }

    func play(_ item: MediaLibraryRecord, queue items: [MediaLibraryRecord] = [], startIndex: Int = 0) {
        guard item.kind == .music || item.kind == .video else { return }
        invalidateRemoteQueueRequest()
        queue = items.isEmpty ? [item] : items
        queueIndex = min(max(startIndex, 0), queue.count - 1)
        remoteQueue = []
        guard FileManager.default.fileExists(atPath: item.localURL.path) else {
            stop()
            errorMessage = "This file is no longer available in the app library. You can remove it and import it again."
            return
        }

        endRemoteSession()
        remoteProvider = nil
        _ = start(item, from: item.localURL, at: item.progressSeconds)
    }

    func playRemote(
        _ item: MediaLibraryRecord,
        session: JellyfinPlaybackSession,
        provider: JellyfinProvider,
        queue items: [MediaLibraryRecord] = [],
        serverQueue: [JellyfinLibraryEntry] = [],
        startIndex: Int = 0
    ) {
        guard item.kind == .music || item.kind == .video else { return }
        invalidateRemoteQueueRequest()
        endRemoteSession()
        queue = items.isEmpty ? [item] : items
        queueIndex = min(max(startIndex, 0), queue.count - 1)
        remoteQueue = serverQueue
        remoteSession = session
        remoteProvider = provider
        lastRemoteProgressReport = .now
        guard start(item, from: session.streamURL, at: item.progressSeconds) else {
            endRemoteSession()
            return
        }
        Task { await provider.reportPlaybackStarted(session, positionSeconds: item.progressSeconds) }
    }

    @discardableResult
    private func start(_ item: MediaLibraryRecord, from url: URL, at position: Double) -> Bool {

        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            stop()
            errorMessage = "Audio playback could not start: \(error.localizedDescription)"
            return false
        }

        shouldResumeAfterInterruption = false
        currentItem = item
        externalSubtitleCues = []
        externalSubtitleDelaySeconds = 0
        item.lastOpenedAt = .now
        videoAudioGroup = nil
        videoSubtitleGroup = nil
        videoAudioOptions = []
        videoSubtitleOptions = []
        videoAudioTrackTitles = []
        videoSubtitleTrackTitles = []
        let playerItem = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: playerItem)
        if item.kind == .video {
            Task { await loadVideoTrackOptions(from: playerItem.asset, itemID: item.id) }
        }
        if position > 0 {
            player.seek(to: CMTime(seconds: position, preferredTimescale: 600))
        }
        player.play()
        isPlaying = true
        errorMessage = nil
        refreshProgress()
        updateNowPlayingInfo(refreshArtwork: true)
        return true
    }

    func togglePlayback() {
        guard currentItem != nil else { return }
        shouldResumeAfterInterruption = false
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
        updateNowPlayingInfo()
    }

    func playNext() {
        guard !queue.isEmpty else { return }
        let nextIndex = (queueIndex + 1) % queue.count
        if !remoteQueue.isEmpty {
            requestRemoteQueueItem(at: nextIndex)
        } else {
            queueIndex = nextIndex
            play(queue[queueIndex], queue: queue, startIndex: queueIndex)
        }
    }

    func playQueuedItem(at index: Int) {
        guard queue.indices.contains(index) else { return }
        if !remoteQueue.isEmpty {
            requestRemoteQueueItem(at: index)
        } else {
            play(queue[index], queue: queue, startIndex: index)
        }
    }

    func moveUpcomingItem(from source: Int, to destination: Int) {
        let startIndex = queueIndex + 1
        let upcomingCount = queue.count - startIndex
        guard source >= 0, source < upcomingCount,
              destination >= 0, destination < upcomingCount else { return }
        let item = queue.remove(at: startIndex + source)
        queue.insert(item, at: startIndex + destination)
        if !remoteQueue.isEmpty {
            let remoteItem = remoteQueue.remove(at: startIndex + source)
            remoteQueue.insert(remoteItem, at: startIndex + destination)
        }
    }

    func removeUpcomingItem(at index: Int) {
        let absoluteIndex = queueIndex + 1 + index
        guard absoluteIndex > queueIndex, queue.indices.contains(absoluteIndex) else { return }
        queue.remove(at: absoluteIndex)
        if !remoteQueue.isEmpty, remoteQueue.indices.contains(absoluteIndex) {
            remoteQueue.remove(at: absoluteIndex)
        }
    }

    private func advanceAfterCompletion() {
        guard queueIndex + 1 < queue.count else { stop(); return }
        let nextIndex = queueIndex + 1
        if !remoteQueue.isEmpty {
            requestRemoteQueueItem(at: nextIndex)
        } else {
            queueIndex = nextIndex
            play(queue[queueIndex], queue: queue, startIndex: queueIndex)
        }
    }

    func playPrevious() {
        guard !queue.isEmpty else { return }
        if elapsedSeconds > 3 { seek(to: 0); return }
        let previousIndex = (queueIndex - 1 + queue.count) % queue.count
        if !remoteQueue.isEmpty {
            requestRemoteQueueItem(at: previousIndex)
        } else {
            queueIndex = previousIndex
            play(queue[queueIndex], queue: queue, startIndex: queueIndex)
        }
    }

    private func requestRemoteQueueItem(at index: Int) {
        guard queue.indices.contains(index), remoteQueue.indices.contains(index),
              let provider = remoteProvider else { return }
        let requestID = UUID()
        remoteQueueRequestID = requestID
        Task { await playRemoteQueueItem(at: index, requestID: requestID, provider: provider) }
    }

    private func playRemoteQueueItem(at index: Int, requestID: UUID, provider: JellyfinProvider) async {
        guard remoteQueueRequestID == requestID, remoteProvider === provider,
              queue.indices.contains(index), remoteQueue.indices.contains(index) else { return }
        let record = queue[index]
        do {
            let session = try await provider.preparePlayback(for: remoteQueue[index])
            guard remoteQueueRequestID == requestID, remoteProvider === provider else { return }
            endRemoteSession()
            remoteProvider = provider
            remoteSession = session
            lastRemoteProgressReport = .now
            queueIndex = index
            guard start(record, from: session.streamURL, at: record.progressSeconds) else {
                endRemoteSession()
                return
            }
            Task { await provider.reportPlaybackStarted(session, positionSeconds: record.progressSeconds) }
        } catch {
            guard remoteQueueRequestID == requestID, remoteProvider === provider else { return }
            provider.handlePlaybackFailure(error)
            errorMessage = "Could not start the next Jellyfin track: \(error.localizedDescription)"
        }
    }

    private func handlePlaybackFailure(itemID: ObjectIdentifier, message: String) {
        guard let currentPlayerItem = player.currentItem,
              ObjectIdentifier(currentPlayerItem) == itemID else { return }
        player.pause()
        isPlaying = false
        errorMessage = "Playback failed: \(message)"
        endRemoteSession()
        updateNowPlayingInfo()
    }

    private func handlePlaybackStall(itemID: ObjectIdentifier) {
        guard let currentPlayerItem = player.currentItem,
              ObjectIdentifier(currentPlayerItem) == itemID else { return }
        errorMessage = Self.bufferingMessage
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        elapsedSeconds = seconds
        currentItem?.progressSeconds = seconds
        updateNowPlayingInfo()
    }

    func selectVideoAudioTrack(_ index: Int) {
        guard videoAudioOptions.indices.contains(index), let group = videoAudioGroup else { return }
        player.currentItem?.select(videoAudioOptions[index], in: group)
    }

    func selectVideoSubtitleTrack(_ index: Int?) {
        guard let group = videoSubtitleGroup else { return }
        externalSubtitleCues = []
        let option = index.flatMap { videoSubtitleOptions.indices.contains($0) ? videoSubtitleOptions[$0] : nil }
        player.currentItem?.select(option, in: group)
    }

    @discardableResult
    func useExternalSubtitles(_ cues: [ExternalSubtitleCue], for itemID: String) -> Bool {
        guard currentItem?.id == itemID, currentItem?.kind == .video else { return false }
        externalSubtitleCues = cues
        externalSubtitleDelaySeconds = 0
        if let videoSubtitleGroup {
            player.currentItem?.select(nil, in: videoSubtitleGroup)
        }
        return true
    }

    func clearExternalSubtitles() {
        externalSubtitleCues = []
        externalSubtitleDelaySeconds = 0
    }

    func adjustExternalSubtitleDelay(by seconds: Double) {
        guard seconds.isFinite, !externalSubtitleCues.isEmpty else { return }
        externalSubtitleDelaySeconds = min(10, max(-10, externalSubtitleDelaySeconds + seconds))
    }

    private func loadVideoTrackOptions(from asset: AVAsset, itemID: String) async {
        // AVAsset is not Sendable. Load its selection groups sequentially so
        // Swift 6 does not send the same asset into two concurrent child tasks.
        let audioGroup = try? await asset.loadMediaSelectionGroup(for: .audible)
        let subtitleGroup = try? await asset.loadMediaSelectionGroup(for: .legible)
        guard currentItem?.id == itemID else { return }

        videoAudioGroup = audioGroup
        videoSubtitleGroup = subtitleGroup
        videoAudioOptions = audioGroup?.options ?? []
        videoSubtitleOptions = subtitleGroup?.options ?? []
        videoAudioTrackTitles = videoAudioOptions.map(\.displayName)
        videoSubtitleTrackTitles = videoSubtitleOptions.map(\.displayName)
        if !externalSubtitleCues.isEmpty, let subtitleGroup {
            player.currentItem?.select(nil, in: subtitleGroup)
        }
    }

    func refreshProgress() {
        guard let currentItem else { return }
        let elapsed = player.currentTime().seconds
        if elapsed.isFinite, elapsed >= 0 {
            elapsedSeconds = elapsed
            currentItem.progressSeconds = elapsed
        }
        let duration = player.currentItem?.duration.seconds ?? 0
        if duration.isFinite, duration > 0 {
            durationSeconds = duration
            currentItem.durationSeconds = duration
        }
        isPlaying = player.rate > 0
        if isPlaying, errorMessage == Self.bufferingMessage { errorMessage = nil }
        updateNowPlayingInfo()
        if let remoteSession, let remoteProvider {
            let now = Date.now
            if durationSeconds > 0, elapsedSeconds >= durationSeconds - 1 {
                endRemoteSession()
            } else if now.timeIntervalSince(lastRemoteProgressReport) >= 15 {
                lastRemoteProgressReport = now
                Task {
                    await remoteProvider.reportPlaybackProgress(
                        remoteSession,
                        positionSeconds: elapsedSeconds,
                        isPaused: !isPlaying
                    )
                }
            }
        }
    }

    func removeFromQueue(itemID: String) {
        guard queue.contains(where: { $0.id == itemID }) else { return }
        if currentItem?.id == itemID {
            stop()
            return
        }

        let currentID = currentItem?.id
        queue.removeAll { $0.id == itemID }
        if !remoteQueue.isEmpty {
            remoteQueue.removeAll { $0.id == itemID || "jellyfin:\($0.id)" == itemID }
        }
        if let currentID, let currentIndex = queue.firstIndex(where: { $0.id == currentID }) {
            queueIndex = currentIndex
        } else {
            queueIndex = min(queueIndex, max(queue.count - 1, 0))
        }
    }

    func stop() {
        invalidateRemoteQueueRequest()
        shouldResumeAfterInterruption = false
        endRemoteSession()
        player.pause()
        player.replaceCurrentItem(with: nil)
        currentItem = nil
        externalSubtitleCues = []
        isPlaying = false
        elapsedSeconds = 0
        durationSeconds = 0
        queue = []
        remoteQueue = []
        remoteProvider = nil
        queueIndex = 0
        videoAudioGroup = nil
        videoSubtitleGroup = nil
        videoAudioOptions = []
        videoSubtitleOptions = []
        videoAudioTrackTitles = []
        videoSubtitleTrackTitles = []
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func stopServerPlaybackBeforeDisconnect() async {
        guard currentItem?.origin == "Jellyfin" else { return }
        let session = remoteSession
        let provider = remoteProvider
        let position = elapsedSeconds
        remoteSession = nil
        remoteProvider = nil
        stop()
        if let session, let provider {
            await provider.reportPlaybackStopped(session, positionSeconds: position)
        }
    }

    private func endRemoteSession() {
        guard let remoteSession, let remoteProvider else { return }
        let position = elapsedSeconds
        self.remoteSession = nil
        if remoteQueue.isEmpty { self.remoteProvider = nil }
        Task { await remoteProvider.reportPlaybackStopped(remoteSession, positionSeconds: position) }
    }

    private func invalidateRemoteQueueRequest() {
        remoteQueueRequestID = UUID()
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            guard self != nil else { return .noSuchContent }
            Task { @MainActor [weak self] in self?.toggleToPlaying() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            guard self != nil else { return .noSuchContent }
            Task { @MainActor [weak self] in self?.toggleToPaused() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            guard self != nil else { return .noSuchContent }
            Task { @MainActor [weak self] in self?.playNext() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            guard self != nil else { return .noSuchContent }
            Task { @MainActor [weak self] in self?.playPrevious() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard self != nil, let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor [weak self] in self?.seek(to: position) }
            return .success
        }
    }

    private func toggleToPlaying() {
        shouldResumeAfterInterruption = false
        if !isPlaying { togglePlayback() }
    }

    private func toggleToPaused() {
        shouldResumeAfterInterruption = false
        if isPlaying { togglePlayback() }
    }

    private func updateNowPlayingInfo(refreshArtwork: Bool = false) {
        guard let currentItem else { return }
        var info = refreshArtwork ? [:] : MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info.merge([
            MPMediaItemPropertyTitle: currentItem.title,
            MPMediaItemPropertyArtist: currentItem.creator,
            MPMediaItemPropertyAlbumTitle: currentItem.collection,
            MPMediaItemPropertyPlaybackDuration: durationSeconds,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsedSeconds,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]) { _, new in new }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info

        guard refreshArtwork, let url = currentItem.artworkURL else { return }
        let itemID = currentItem.id
        Task { [weak self] in
            guard let data = await ArtworkDataCache.shared.data(for: url),
                  let image = UIImage(data: data),
                  let self, self.currentItem?.id == itemID else { return }
            var updatedInfo = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
            updatedInfo[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            MPNowPlayingInfoCenter.default().nowPlayingInfo = updatedInfo
        }
    }
}
