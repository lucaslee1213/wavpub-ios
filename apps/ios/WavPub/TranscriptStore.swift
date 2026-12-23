import Foundation
import Combine

@MainActor
final class TranscriptStore: ObservableObject {
    @Published private(set) var episodeID: String?
    @Published private(set) var episode: Episode?
    @Published private(set) var status: TranscriptStatus = .none
    @Published private(set) var statusMessage: String = ""
    @Published private(set) var lines: [TranscriptLine] = []
    @Published private(set) var volatileText: String?
    @Published private(set) var source: TranscriptSource?
    @Published private(set) var coveredUntil: Double = 0
    @Published private(set) var isComplete = false

    let player: PlayerModel
    let downloads: DownloadManager
    let settings: SettingsStore
    let metadataResolver: EpisodeMetadataResolver

    private var loadTask: Task<Void, Never>?
    private var localTask: Task<Void, Never>?
    private var runID = UUID()
    private var lastSavedLineCount = 0
    private var lastSavedAt = Date.distantPast
    private var pendingVolatile: String?
    private var volatileFlushTask: Task<Void, Never>?
    private var lastVolatileFlush = Date.distantPast

    init(player: PlayerModel, downloads: DownloadManager, settings: SettingsStore, metadataResolver: EpisodeMetadataResolver) {
        self.player = player
        self.downloads = downloads
        self.settings = settings
        self.metadataResolver = metadataResolver
    }

    // MARK: Entry point from playback

    func handleEpisodeStarted(_ episode: Episode, localURL: URL?) {
        let key = episode.cacheKey
        if episodeID == key {
            if status == .needsLocal || status == .failed {
                // Keep the existing partial document and offer resume.
            }
            return
        }
        cancelWork()
        episodeID = key
        self.episode = episode
        lines = []
        volatileText = nil
        source = nil
        coveredUntil = 0
        isComplete = false
        statusMessage = ""

        if let cached = Self.loadDocument(episodeID: key), !cached.lines.isEmpty {
            apply(document: cached)
            if cached.isComplete {
                status = .ready
                statusMessage = cached.source == .vtt ? "VTT 逐字稿" : "本机逐字稿"
                return
            }
            if cached.source == .local {
                if settings.autoTranscribeOnPlay {
                    beginLocalTranscription(resuming: true)
                } else {
                    status = .needsLocal
                    statusMessage = "已由本机转写到 \(TimeFormat.clock(cached.coveredUntil))，可继续生成"
                }
                return
            }
        }

        let run = UUID()
        runID = run
        if let rawURL = episode.transcriptURL, !rawURL.isEmpty {
            status = .loading
            statusMessage = "正在读取逐字稿…"
            loadTask = Task { [weak self] in
                guard let self else { return }
                let loaded = await self.loadBestAvailableRemoteTranscript(episode: episode, run: run)
                if !Task.isCancelled, self.runID == run, !loaded {
                    self.handleNoRemoteTranscript(episode: episode, reason: "RSS 逐字稿加载失败，将使用本机转写")
                }
            }
        } else if episode.transcriptURL == "" {
            // The RSS itself had no podcast:transcript tag, but WavPub may still
            // expose the official VTT for this episode's UUIDs.
            if episode.officialTranscriptURL != nil {
                status = .loading
                statusMessage = "正在检查声湃官方逐字稿…"
                loadTask = Task { [weak self] in
                    guard let self else { return }
                    let loaded = await self.loadBestAvailableRemoteTranscript(episode: episode, run: run)
                    if !Task.isCancelled, self.runID == run, !loaded {
                        self.handleNoRemoteTranscript(episode: episode, reason: "这期节目的 RSS 没有提供 VTT 逐字稿")
                    }
                }
            } else {
                handleNoRemoteTranscript(episode: episode, reason: "这期节目的 RSS 没有提供 VTT 逐字稿")
            }
        } else {
            // Episode from the wav.pub home page: resolve its RSS metadata and
            // read VTT directly when available.
            status = .loading
            statusMessage = "正在检查这期节目的 VTT…"
            loadTask = Task { [weak self] in
                await self?.resolveMetadataThenLoad(episode: episode, run: run)
            }
        }
    }

    /// Reads RSS metadata for an episode, then switches to its VTT when
    /// available or falls back to local transcription.
    private func resolveMetadataThenLoad(episode: Episode, run: UUID) async {
        let result = await metadataResolver.resolveTranscript(for: episode)
        guard !Task.isCancelled, runID == run else { return }
        let enriched = result.episode
        self.episode = enriched
        player.updateCurrentEpisodeMetadata(enriched)
        if enriched.hasRSSVTT, let url = enriched.transcriptURL, !url.isEmpty {
            status = .loading
            statusMessage = "正在读取逐字稿…"
            if await loadBestAvailableRemoteTranscript(episode: enriched, run: run) { return }
            guard !Task.isCancelled, runID == run else { return }
            handleNoRemoteTranscript(episode: enriched, reason: "RSS 逐字稿加载失败，将使用本机转写")
        } else if enriched.officialTranscriptURL != nil {
            status = .loading
            statusMessage = "正在检查声湃官方逐字稿…"
            if await loadBestAvailableRemoteTranscript(episode: enriched, run: run) { return }
            guard !Task.isCancelled, runID == run else { return }
            handleNoRemoteTranscript(episode: enriched, reason: "这期节目的 RSS 没有提供 VTT 逐字稿")
        } else if result.feedFetched {
            let reason = enriched.feedURL == nil ? "未能找到这期的 RSS 地址" : "这期节目的 RSS 没有提供 VTT 逐字稿"
            handleNoRemoteTranscript(episode: enriched, reason: reason)
        } else {
            let detail = result.errorMessage.map { "（\($0)）" } ?? ""
            handleNoRemoteTranscript(episode: enriched, reason: "暂时无法读取这期的 RSS 逐字稿\(detail)")
        }
    }

    /// Manual CTA from the lyrics screen.
    func requestLocalTranscription() {
        guard episode != nil, status != .transcribing else { return }
        if status == .ready { return }
        beginLocalTranscription(resuming: source == .local && !isComplete)
    }

    func beginLocalTranscription(resuming: Bool) {
        guard let episode else { return }
        cancelWork()
        let run = UUID()
        runID = run
        status = .transcribing
        volatileText = nil
        statusMessage = "准备本机逐字稿…"
        var startAt: Double = 0
        var prefix: [TranscriptLine] = []
        if resuming, let doc = Self.loadDocument(episodeID: episode.cacheKey), doc.source == .local, !doc.lines.isEmpty {
            apply(document: doc)
            startAt = doc.coveredUntil
            prefix = doc.lines.filter { $0.start < startAt - 0.05 }
        } else {
            // Prioritise what the listener is hearing right now; if they just pressed
            // play at the beginning this is simply 0.
            let now = player.currentTime
            startAt = now > 8 ? max(0, now - 2) : 0
            lines = []
            coveredUntil = startAt
            source = .local
            isComplete = false
        }

        localTask = Task { [weak self] in
            guard let self else { return }
            var localURL = await self.downloads.ensureLocalFile(for: episode)
            if localURL == nil, !Task.isCancelled {
                // One automatic retry for flaky mobile networks.
                try? await Task.sleep(nanoseconds: 900_000_000)
                await MainActor.run {
                    guard self.runID == run else { return }
                    self.downloads.clearFailure(for: episode.cacheKey)
                }
                localURL = await self.downloads.ensureLocalFile(for: episode)
            }
            guard let localURL else {
                await MainActor.run {
                    guard self.runID == run else { return }
                    self.status = .failed
                    self.statusMessage = "音频缓存失败，无法在本机转写。请检查网络后重试。"
                    self.localTask = nil
                }
                return
            }
            if Task.isCancelled { return }

            let maxAttempts = 2
            var lastError: Error?
            attempts: for attempt in 0..<maxAttempts {
                if Task.isCancelled { return }
                let attemptInfo: (start: Double, prefix: [TranscriptLine]) = await MainActor.run {
                    guard self.runID == run else { return (startAt, prefix) }
                    if attempt == 0 {
                        return (startAt, prefix)
                    }
                    // Resume from the last finalized line after an interrupted attempt.
                    let resume = max(0, self.coveredUntil - 0.05)
                    let kept = self.lines.filter { $0.start < resume - 0.05 }
                    return (resume, kept)
                }
                let attemptStart = attemptInfo.start
                let attemptPrefix = attemptInfo.prefix
                await MainActor.run {
                    guard self.runID == run else { return }
                    self.status = .transcribing
                    self.statusMessage = attempt == 0 ? "正在启动本机听写…" : "转写中断，正在自动重试…"
                }
                let callbacks = LocalSpeechTranscriber.Callbacks(
                    onStatus: { [weak self] message in
                        guard let self, self.runID == run else { return }
                        self.statusMessage = message
                    },
                    onLines: { [weak self] newLines, volatile in
                        guard let self, self.runID == run else { return }
                        self.receiveLocalLines(prefix: attemptPrefix, newLines: newLines, volatile: volatile, startAt: attemptStart, sample: episode.cacheKey, run: run)
                    }
                )
                do {
                    _ = try await LocalSpeechTranscriber.shared.transcribe(
                        audioURL: localURL,
                        startAt: attemptStart,
                        callbacks: callbacks
                    )
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        guard self.runID == run else { return }
                        self.finishLocalTranscription(run: run)
                    }
                    return
                } catch is CancellationError {
                    return
                } catch {
                    lastError = error
                    if Task.isCancelled { return }
                    // Permanent local errors (unsupported device, empty audio…) do not
                    // benefit from an automatic retry.
                    if let local = error as? LocalSpeechError {
                        switch local {
                        case .unavailable, .unsupportedLocale, .emptyAudio, .noConverter:
                            break attempts
                        case .noAudioFormat:
                            break
                        }
                    }
                    await MainActor.run {
                        guard self.runID == run else { return }
                        self.persistIfNeeded(force: true)
                    }
                    if attempt < maxAttempts - 1 {
                        await MainActor.run {
                            guard self.runID == run else { return }
                            self.status = .transcribing
                            self.statusMessage = "转写中断，正在自动重试…"
                        }
                        try? await Task.sleep(nanoseconds: 1_100_000_000)
                        continue
                    }
                    break
                }
            }

            await MainActor.run {
                guard self.runID == run else { return }
                self.localTask = nil
                self.status = .failed
                let detail = lastError.map { Self.friendlyTranscriptionError($0) } ?? "未知错误"
                self.statusMessage = "本机转写失败：\(detail)"
                self.volatileText = nil
                self.persistIfNeeded(force: true)
            }
        }
    }

    private static func friendlyTranscriptionError(_ error: Error) -> String {
        if let local = error as? LocalSpeechError, let message = local.errorDescription { return message }
        let ns = error as NSError
        if ns.domain.lowercased().contains("speech") {
            return "系统听写服务暂时不可用（\(ns.code)），已自动重试仍失败，请稍后再试"
        }
        return error.localizedDescription
    }

    // MARK: Remote VTT

    /// Tries the RSS-provided transcript first, then falls back to the canonical
    /// WavPub official VTT URL when available. Returns true when a VTT was
    /// downloaded and parsed.
    private func loadBestAvailableRemoteTranscript(episode: Episode, run: UUID) async -> Bool {
        let preferred = episode.transcriptURL ?? ""
        if !preferred.isEmpty {
            if await loadRemoteTranscript(episode: episode, run: run, urlString: preferred, type: episode.transcriptType) {
                return true
            }
            guard !Task.isCancelled, runID == run else { return false }
        }
        if let official = episode.officialTranscriptURL, official != preferred {
            if await loadRemoteTranscript(episode: episode, run: run, urlString: official, type: "text/vtt") {
                return true
            }
        }
        return false
    }

    @discardableResult
    private func loadRemoteTranscript(episode: Episode, run: UUID, urlString: String, type: String?) async -> Bool {
        guard let url = URL(string: urlString) else { return false }
        let type = (type ?? "text/vtt").lowercased()
        guard type.contains("vtt") || type.contains("srt") || type.contains("subrip") || type.contains("text/plain") || type.isEmpty else {
            return false
        }
        do {
            var request = URLRequest(url: url)
            request.setValue("WavPubCompanion/0.1 (iOS podcast client)", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 25
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            guard !Task.isCancelled, runID == run else { return false }
            let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
            let parsed = VTTTranscriptParser.parse(text)
            guard !parsed.isEmpty else {
                return false
            }
            let doc = TranscriptDocument(
                episodeID: episode.cacheKey,
                source: .vtt,
                lines: parsed,
                updatedAt: Date(),
                coveredUntil: parsed.last?.end ?? 0,
                isComplete: true
            )
            apply(document: doc)
            status = .ready
            statusMessage = "VTT 逐字稿"
            saveDocument(doc)
            return true
        } catch {
            return false
        }
    }

    private func handleNoRemoteTranscript(episode: Episode, reason: String) {
        if settings.autoTranscribeOnPlay {
            beginLocalTranscription(resuming: false)
        } else {
            status = .needsLocal
            statusMessage = "\(reason)，点击下方按钮由本机生成"
        }
    }

    // MARK: Local callbacks

    private func receiveLocalLines(prefix: [TranscriptLine], newLines: [TranscriptLine], volatile: String?, startAt: Double, sample: String, run: UUID) {
        guard runID == run else { return }
        // Only mutate observed properties when their values actually changed:
        // partial-result callbacks fire several times per second and redundant
        // @Published writes re-rendered the player and lyric list needlessly.
        let merged = (prefix + newLines).sorted { $0.start < $1.start }
        if lines != merged { lines = merged }
        if source != .local { source = .local }
        let trimmed = volatile?.trimmingCharacters(in: .whitespacesAndNewlines)
        if volatileText != trimmed { publishVolatile(trimmed) }
        let newCovered = max(coveredUntil, max(startAt, newLines.last?.end ?? startAt))
        if newCovered != coveredUntil {
            coveredUntil = newCovered
            let message = "本机转写中 · 已到 \(TimeFormat.clock(newCovered))"
            if statusMessage != message { statusMessage = message }
        }
        persistIfNeeded(force: false)
    }

    /// Coalesces provisional text updates to at most ~5 per second so rapid
    /// partial-result callbacks never flood the lyric list with re-renders.
    private func publishVolatile(_ value: String?) {
        let now = Date()
        let elapsed = now.timeIntervalSince(lastVolatileFlush)
        if value == nil || elapsed >= 0.18 {
            volatileFlushTask?.cancel()
            volatileFlushTask = nil
            pendingVolatile = nil
            lastVolatileFlush = now
            volatileText = value
            return
        }
        pendingVolatile = value
        guard volatileFlushTask == nil else { return }
        let delay = max(0.02, 0.18 - elapsed)
        volatileFlushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.volatileFlushTask = nil
            let next = self.pendingVolatile
            self.pendingVolatile = nil
            self.lastVolatileFlush = Date()
            if self.volatileText != next { self.volatileText = next }
        }
    }

    private func finishLocalTranscription(run: UUID) {
        guard runID == run else { return }
        localTask = nil
        volatileFlushTask?.cancel()
        volatileFlushTask = nil
        pendingVolatile = nil
        volatileText = nil
        isComplete = true
        if let last = lines.last { coveredUntil = max(coveredUntil, last.end) }
        status = lines.isEmpty ? .failed : .ready
        statusMessage = lines.isEmpty ? "本机转写没有识别到语音内容" : "本机逐字稿"
        source = .local
        persistIfNeeded(force: true)
    }

    private func persistIfNeeded(force: Bool) {
        guard force || lines.count - lastSavedLineCount >= 3 || Date().timeIntervalSince(lastSavedAt) > 4 else { return }
        guard let episodeID else { return }
        let doc = TranscriptDocument(
            episodeID: episodeID,
            source: source ?? .local,
            lines: lines,
            updatedAt: Date(),
            coveredUntil: coveredUntil,
            isComplete: isComplete
        )
        saveDocument(doc)
        lastSavedLineCount = lines.count
        lastSavedAt = Date()
    }

    // MARK: Helpers

    private func apply(document: TranscriptDocument) {
        lines = document.lines
        source = document.source
        coveredUntil = document.coveredUntil
        isComplete = document.isComplete
        volatileText = nil
        lastSavedLineCount = document.lines.count
        lastSavedAt = document.updatedAt
    }

    private func cancelWork() {
        loadTask?.cancel()
        loadTask = nil
        localTask?.cancel()
        localTask = nil
        volatileFlushTask?.cancel()
        volatileFlushTask = nil
        pendingVolatile = nil
        runID = UUID()
    }

    private static var transcriptDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WavPub/Transcripts", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    private static func fileURL(for episodeID: String) -> URL {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let safe = String(episodeID.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return transcriptDirectory.appendingPathComponent("\(safe).json")
    }

    static func loadDocument(episodeID: String) -> TranscriptDocument? {
        guard let data = try? Data(contentsOf: fileURL(for: episodeID)) else { return nil }
        return try? JSONDecoder().decode(TranscriptDocument.self, from: data)
    }

    private func saveDocument(_ document: TranscriptDocument) {
        // Encode + atomic write on a serial utility queue; keeps long-running
        // playback/transcription free of synchronous disk I/O on the main actor.
        let url = Self.fileURL(for: document.episodeID)
        Self.writeQueue.async {
            guard let data = try? JSONEncoder().encode(document) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    private nonisolated static let writeQueue = DispatchQueue(label: "pub.wav.transcript-write", qos: .utility)

    func hasSavedTranscript(episodeID: String) -> Bool {
        Self.loadDocument(episodeID: episodeID) != nil
    }
}
