import Foundation
import AVFoundation
import MediaPlayer
import UIKit
import Combine

private struct LastPlaybackState: Codable {
    var episode: Episode
    var position: Double
    var duration: Double
    var updatedAt: Date
}

/// High-frequency playback clock kept separate from PlayerModel so that
/// 4×/second progress ticks only invalidate the full player and lyric views —
/// not the tab root, Home, Library or the mini player.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
}

@MainActor
final class PlayerModel: NSObject, ObservableObject {
    @Published private(set) var currentEpisode: Episode?
    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = false
    let clock = PlaybackClock()

    var currentTime: Double {
        get { clock.currentTime }
        set {
            guard clock.currentTime != newValue else { return }
            clock.currentTime = newValue
        }
    }

    var duration: Double {
        get { clock.duration }
        set {
            guard clock.duration != newValue else { return }
            clock.duration = newValue
        }
    }
    @Published var rate: Float = 1.0 {
        didSet {
            if isPlaying { player.rate = rate }
            updateNowPlaying()
        }
    }
    @Published var errorMessage: String?
    @Published private(set) var usingLocalFile = false

    /// Called when a new episode actually starts playing (not on resume).
    var onEpisodeStarted: ((Episode, URL?) -> Void)?
    /// Called with (episode, position, duration, finished) for WavPub account sync.
    var onPlaybackProgress: ((Episode, Double, Double, Bool) -> Void)?

    let settings: SettingsStore
    let downloads: DownloadManager

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()
    private var artwork: MPMediaItemArtwork?
    private var artworkTask: Task<Void, Never>?
    private var lastNowPlayingTick = 0.0
    private var interruptionObserver: NSObjectProtocol?
    private var currentEpisodeID: String?
    private var lastReportWall = Date.distantPast
    private var lastReportPosition: Double = 0
    private var needsItemSetup = false
    private var episodeStartedForCurrent = false
    private var lastPersistWall = Date.distantPast
    private var isSeeking = false
    private var seekGeneration = 0

    init(downloads: DownloadManager, settings: SettingsStore) {
        self.downloads = downloads
        self.settings = settings
        super.init()
        player.automaticallyWaitsToMinimizeStalling = false
        configureAudioSession()
        configureRemoteCommands()
        installTimeObserver()
        observeSettings()
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handlePlaybackEnded() }
        }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            Task { @MainActor in self?.handleInterruption(note) }
        }
        // Restore the last played episode paused at its saved position. Skipped for
        // DEBUG launch automation so tests start from a known state.
        let env = ProcessInfo.processInfo.environment
        if env["WAVPUB_AUTOMATION"] == nil || env["WAVPUB_ALLOW_RESTORE"] == "1" {
            restoreLastPlaybackIfNeeded()
        }
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
    }

    // MARK: Setup

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
        } catch {
            errorMessage = "音频会话初始化失败：\(error.localizedDescription)"
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.play() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.skipForwardCommand.addTarget { [weak self] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval
            Task { @MainActor in
                guard let self else { return }
                self.seek(to: self.currentTime + (interval ?? Double(self.settings.skipForward)))
            }
            return .success
        }
        center.skipBackwardCommand.addTarget { [weak self] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval
            Task { @MainActor in
                guard let self else { return }
                self.seek(to: self.currentTime - (interval ?? Double(self.settings.skipBackward)))
            }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = positionEvent.positionTime
            Task { @MainActor in self?.seek(to: time) }
            return .success
        }
        center.nextTrackCommand.isEnabled = false
        center.previousTrackCommand.isEnabled = false
        applySkipIntervals()
    }

    private func applySkipIntervals() {
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: settings.skipForward)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: settings.skipBackward)]
        center.skipForwardCommand.isEnabled = true
        center.skipBackwardCommand.isEnabled = true
    }

    private func observeSettings() {
        settings.$skipForward
            .removeDuplicates()
            .sink { [weak self] _ in Task { @MainActor in self?.applySkipIntervals() } }
            .store(in: &cancellables)
        settings.$skipBackward
            .removeDuplicates()
            .sink { [weak self] _ in Task { @MainActor in self?.applySkipIntervals() } }
            .store(in: &cancellables)
    }

    private func installTimeObserver() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self, !self.needsItemSetup else { return }
                let seconds = time.seconds
                if seconds.isFinite, !self.isSeeking { self.currentTime = max(0, seconds) }
                let itemDuration = self.player.currentItem?.duration.seconds ?? 0
                if itemDuration.isFinite, itemDuration > 0 {
                    self.duration = itemDuration
                } else if let fallback = self.currentEpisode?.durationSec, fallback > 0 {
                    self.duration = Double(fallback)
                }
                let playing = self.player.timeControlStatus == .playing
                if self.isPlaying != playing { self.isPlaying = playing }
                let now = Date().timeIntervalSince1970
                if now - self.lastNowPlayingTick >= 1.0 {
                    self.lastNowPlayingTick = now
                    self.updateNowPlaying()
                }
                if playing {
                    self.reportProgress(finished: false, force: false)
                    self.persistPlaybackState(force: false)
                }
            }
        }
    }

    // MARK: Playback

    func play(_ episode: Episode) {
        if currentEpisodeID == episode.cacheKey, currentEpisode != nil {
            play()
            return
        }
        let local = downloads.localURL(for: episode.cacheKey)
        let source: URL?
        if let local {
            source = local
        } else {
            source = URL(string: episode.audioURL)
        }
        guard let source else {
            errorMessage = "这一期没有可用的音频地址"
            return
        }
        currentEpisode = episode
        currentEpisodeID = episode.cacheKey
        currentTime = 0
        duration = Double(episode.durationSec)
        rate = 1.0
        lastReportWall = .distantPast
        lastReportPosition = 0
        needsItemSetup = false
        episodeStartedForCurrent = true
        isSeeking = false
        seekGeneration += 1
        setupPlayerItem(for: episode, source: source, startAt: 0)
        onEpisodeStarted?(episode, local)
        persistPlaybackState(force: true)
    }

    /// Creates the AVPlayer item for the current episode and starts playback.
    private func setupPlayerItem(for episode: Episode, source: URL, startAt: Double) {
        errorMessage = nil
        usingLocalFile = source.isFileURL
        isLoading = true
        artwork = nil
        artworkTask?.cancel()
        loadArtwork(for: episode)

        let item = AVPlayerItem(url: source)
        statusObservation?.invalidate()
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.currentEpisodeID == episode.cacheKey else { return }
                if item.status == .readyToPlay {
                    self.isLoading = false
                    let seconds = item.duration.seconds
                    if seconds.isFinite, seconds > 0 { self.duration = seconds }
                } else if item.status == .failed {
                    self.isLoading = false
                    self.isPlaying = false
                    self.errorMessage = "音频加载失败：\(item.error?.localizedDescription ?? "未知错误")"
                }
            }
        }
        player.replaceCurrentItem(with: item)
        if startAt > 0.25 {
            seekGeneration += 1
            let generation = seekGeneration
            isSeeking = true
            let target = CMTime(seconds: startAt, preferredTimescale: 600)
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
                Task { @MainActor in
                    guard let self, self.seekGeneration == generation else { return }
                    self.isSeeking = false
                    if finished { self.currentTime = startAt }
                    self.updateNowPlaying()
                }
            }
        } else {
            isSeeking = false
        }
        player.rate = rate
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()
        isPlaying = true
        updateNowPlaying()
    }

    func play() {
        guard let episode = currentEpisode else { return }

        // Episode restored from the previous session: build the player item lazily
        // at the saved position, then start playback.
        if needsItemSetup {
            let local = downloads.localURL(for: episode.cacheKey)
            guard let source = local ?? URL(string: episode.audioURL) else {
                errorMessage = "这一期没有可用的音频地址"
                return
            }
            let upper = duration > 0 ? duration : Double(episode.durationSec)
            var resumeAt = max(0, currentTime)
            if upper > 0 {
                resumeAt = min(resumeAt, upper)
                if resumeAt >= upper - 0.4 { resumeAt = 0 }
            }
            needsItemSetup = false
            currentTime = resumeAt
            lastReportWall = .distantPast
            lastReportPosition = resumeAt
            episodeStartedForCurrent = true
            setupPlayerItem(for: episode, source: source, startAt: resumeAt)
            onEpisodeStarted?(episode, local)
            persistPlaybackState(force: true)
            return
        }

        guard player.currentItem != nil else { return }
        if duration > 0, currentTime >= duration - 0.4 {
            seek(to: 0)
        }
        if !episodeStartedForCurrent {
            episodeStartedForCurrent = true
            onEpisodeStarted?(episode, downloads.localURL(for: episode.cacheKey))
        }
        if player.timeControlStatus != .playing {
            player.rate = rate
        }
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        player.pause()
        isPlaying = false
        reportProgress(finished: false, force: true)
        persistPlaybackState(force: true)
        updateNowPlaying()
    }

    func togglePlayPause() {
        if isPlaying { pause() } else { play() }
    }

    func seek(to seconds: Double) {
        guard let episode = currentEpisode else { return }
        let fallbackDuration = Double(episode.durationSec)
        let upper = duration > 0 ? duration : fallbackDuration
        let maxBound = upper > 0 ? upper : max(seconds, 0)
        let clamped = min(max(0, seconds), maxBound)
        currentTime = clamped

        // Restored episode without an AVPlayer item yet: just remember the position.
        if needsItemSetup {
            persistPlaybackState(force: true)
            updateNowPlaying()
            return
        }
        guard player.currentItem != nil else { return }
        seekGeneration += 1
        let generation = seekGeneration
        isSeeking = true
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                // A newer seek (e.g. rapid skip taps) supersedes this completion.
                guard let self, self.seekGeneration == generation else { return }
                self.isSeeking = false
                if finished { self.currentTime = clamped }
                self.updateNowPlaying()
                self.reportProgress(finished: false, force: true)
                self.persistPlaybackState(force: true)
            }
        }
    }

    func skipForward() { seek(to: currentTime + Double(settings.skipForward)) }
    func skipBackward() { seek(to: currentTime - Double(settings.skipBackward)) }

    func setRate(_ value: Float) {
        rate = min(3.0, max(0.5, value))
    }

    /// Called after a download finishes so an active remote stream can switch on next play.
    func refreshSourceIfDownloaded() {
        guard let episode = currentEpisode, !usingLocalFile,
              let local = downloads.localURL(for: episode.cacheKey) else { return }
        // Do not interrupt current playback; the next play() will use the local copy.
        _ = local
    }

    func clear() {
        pause()
        player.replaceCurrentItem(with: nil)
        currentEpisode = nil
        currentEpisodeID = nil
        currentTime = 0
        duration = 0
        usingLocalFile = false
        needsItemSetup = false
        episodeStartedForCurrent = false
        isSeeking = false
        seekGeneration += 1
        try? FileManager.default.removeItem(at: Self.lastPlaybackURL)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func handlePlaybackEnded() {
        isPlaying = false
        isSeeking = false
        if duration > 0 { currentTime = duration }
        reportProgress(finished: true, force: true)
        persistPlaybackState(force: true)
        updateNowPlaying()
    }

    /// Replaces metadata (feed URL, VTT URL…) for the currently playing episode
    /// without interrupting playback. Used when an episode's RSS metadata has
    /// just been resolved.
    func updateCurrentEpisodeMetadata(_ episode: Episode) {
        guard currentEpisodeID == episode.cacheKey else { return }
        currentEpisode = episode
        persistPlaybackState(force: true)
    }

    /// Force a progress report, e.g. when the app enters background.
    func reportNow() {
        reportProgress(finished: false, force: true)
        persistPlaybackState(force: true)
    }

    // MARK: Last playback persistence

    private static var lastPlaybackURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WavPub", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("last-playback.json")
    }

    private func restoreLastPlaybackIfNeeded() {
        guard let data = try? Data(contentsOf: Self.lastPlaybackURL),
              let saved = try? JSONDecoder().decode(LastPlaybackState.self, from: data) else { return }
        let episode = saved.episode
        currentEpisode = episode
        currentEpisodeID = episode.cacheKey
        duration = saved.duration > 0 ? saved.duration : Double(episode.durationSec)
        let upper = duration > 0 ? duration : saved.position
        currentTime = max(0, min(saved.position, upper > 0 ? upper : saved.position))
        rate = 1.0
        isPlaying = false
        isLoading = false
        needsItemSetup = true
        episodeStartedForCurrent = false
        usingLocalFile = downloads.localURL(for: episode.cacheKey) != nil
        lastReportPosition = currentTime
        loadArtwork(for: episode)
        updateNowPlaying()
    }

    private func persistPlaybackState(force: Bool) {
        guard let episode = currentEpisode else { return }
        let now = Date()
        if !force, now.timeIntervalSince(lastPersistWall) < 2.0 { return }
        lastPersistWall = now
        let total = duration > 0 ? duration : Double(episode.durationSec)
        let state = LastPlaybackState(episode: episode, position: currentTime, duration: total, updatedAt: now)
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: Self.lastPlaybackURL, options: .atomic)
    }

    private func reportProgress(finished: Bool, force: Bool) {
        guard let episode = currentEpisode else { return }
        let totalDuration = duration > 0 ? duration : Double(episode.durationSec)
        if finished {
            guard totalDuration > 0 else { return }
            lastReportWall = Date()
            lastReportPosition = totalDuration
            onPlaybackProgress?(episode, totalDuration, totalDuration, true)
            return
        }
        guard currentTime > 0, totalDuration > 0 else { return }
        let now = Date()
        if !force {
            guard now.timeIntervalSince(lastReportWall) >= 20,
                  abs(currentTime - lastReportPosition) >= 5 else { return }
        }
        lastReportWall = now
        lastReportPosition = currentTime
        onPlaybackProgress?(episode, currentTime, totalDuration, false)
    }

    private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began {
            isPlaying = false
        } else if type == .ended {
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            if AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) {
                play()
            }
        }
    }

    // MARK: Now Playing

    private func updateNowPlaying() {
        guard let episode = currentEpisode else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: episode.title,
            MPMediaItemPropertyArtist: episode.showTitle,
            MPMediaItemPropertyAlbumTitle: "声湃",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rate : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        info[MPNowPlayingInfoPropertyExternalContentIdentifier] = episode.cacheKey
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    private func loadArtwork(for episode: Episode) {
        guard let cover = episode.cover, let url = URL(string: cover) else { return }
        artworkTask = Task { [weak self] in
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                guard !Task.isCancelled, let image = UIImage(data: data) else { return }
                await MainActor.run {
                    guard let self, self.currentEpisodeID == episode.cacheKey else { return }
                    self.artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                    self.updateNowPlaying()
                }
            } catch {
                // Artwork is optional for Now Playing.
            }
        }
    }
}
