import Foundation

struct EpisodeResolutionResult {
    let episode: Episode
    let feedFetched: Bool
    let errorMessage: String?
    var vttAvailable: Bool { episode.hasRSSVTT }
}

/// Resolves RSS metadata (especially `podcast:transcript` VTT URLs) for any
/// episode, including episodes opened from the wav.pub home page. Successfully
/// resolved metadata and full episode details are cached on disk.
@MainActor
final class EpisodeMetadataResolver: ObservableObject {
    private struct ResolvedMeta: Codable {
        var feedURL: String?
        var transcriptURL: String
        var transcriptType: String?
        var transcriptLanguage: String?
        var chaptersURL: String?
        var rssGUID: String?
        var wavpubGUID: String?
        var podcastGUID: String?
        var resolverVersion: Int?
        var resolvedAt: Date
    }

    /// v2 resolves canonical WavPub VTT URLs even when the original show RSS
    /// is blocked or omits `podcast:transcript`.
    private static let currentResolverVersion = 2

    private var metadata: [String: ResolvedMeta] = [:]
    private var resolvedEpisodes: [String: Episode] = [:]
    private var details: [String: EpisodeDetailPayload] = [:]
    private var podcastPages: [String: PodcastPagePayload] = [:]
    private var brandPages: [String: BrandPagePayload] = [:]
    private var categoryPages: [String: CategoryPagePayload] = [:]
    private var inFlightResolutions: [String: Task<EpisodeResolutionResult, Never>] = [:]
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 14
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        session = URLSession(configuration: config)
        loadMetadata()
    }

    // MARK: Synchronous cache access

    func applyCachedMetadata(to episode: Episode) -> Episode {
        guard let episodeID = nonEmpty(episode.episodeID) else { return episode }
        if let resolved = resolvedEpisodes[episodeID] {
            return merged(base: episode, resolved: resolved)
        }
        guard let meta = metadata[episodeID] else { return episode }
        let updated = applying(meta: meta, to: episode)
        resolvedEpisodes[episodeID] = updated
        return updated
    }

    func cachedDetail(for episodeID: String) -> EpisodeDetailPayload? {
        details[episodeID]
    }

    private func nonEmpty(_ value: String) -> String? {
        let trimmed = value.trimmed
        return trimmed.isEmpty ? nil : trimmed
    }

    private func merged(base: Episode, resolved: Episode) -> Episode {
        var result = base
        result.feedURL = result.feedURL ?? resolved.feedURL
        if result.transcriptURL == nil {
            result.transcriptURL = resolved.transcriptURL
            result.transcriptType = result.transcriptType ?? resolved.transcriptType
            result.transcriptLanguage = result.transcriptLanguage ?? resolved.transcriptLanguage
            result.chaptersURL = result.chaptersURL ?? resolved.chaptersURL
        }
        result.rssGUID = result.rssGUID ?? resolved.rssGUID
        result.wavpubGUID = result.wavpubGUID ?? resolved.wavpubGUID
        result.podcastGUID = result.podcastGUID ?? resolved.podcastGUID
        return result
    }

    private func applying(meta: ResolvedMeta, to episode: Episode) -> Episode {
        var result = episode
        result.feedURL = meta.feedURL ?? result.feedURL
        result.transcriptURL = meta.transcriptURL
        result.transcriptType = meta.transcriptType
        result.transcriptLanguage = meta.transcriptLanguage
        result.chaptersURL = meta.chaptersURL ?? result.chaptersURL
        result.rssGUID = meta.rssGUID ?? result.rssGUID
        result.wavpubGUID = meta.wavpubGUID ?? result.wavpubGUID
        result.podcastGUID = meta.podcastGUID ?? result.podcastGUID
        return result
    }

    // MARK: Full episode detail (public wav.pub episode page)

    func fetchDetail(episodeID: String, force: Bool = false) async throws -> EpisodeDetailPayload {
        let key = episodeID.trimmed
        if !force, let cached = details[key] { return cached }
        let payload = try await WavPubCatalogService.shared.fetchEpisodeDetail(key, force: force)
        details[key] = payload
        return payload
    }

    // MARK: Category listings

    func fetchCategoryPage(cat1: String, cat2: String? = nil, page: Int = 1, force: Bool = false) async throws -> CategoryPagePayload {
        let key = "\(cat1.uppercased()):\((cat2 ?? "").uppercased()):\(page)"
        if !force, let cached = categoryPages[key] { return cached }
        let payload = try await WavPubCatalogService.shared.fetchCategoryPage(
            cat1: cat1,
            cat2: cat2,
            page: page,
            force: force
        )
        categoryPages[key] = payload
        return payload
    }

    // MARK: Native podcast & brand pages

    func fetchPodcastPage(showID: String, force: Bool = false) async throws -> PodcastPagePayload {
        let key = showID.trimmed
        if !force, let cached = podcastPages[key] { return cached }
        let payload = try await WavPubCatalogService.shared.fetchPodcastPage(showID: key, force: force)
        podcastPages[key] = payload
        return payload
    }

    func fetchBrandPage(brandID: String, force: Bool = false) async throws -> BrandPagePayload {
        let key = brandID.trimmed
        if !force, let cached = brandPages[key] { return cached }
        let payload = try await WavPubCatalogService.shared.fetchBrandPage(brandID: key, force: force)
        brandPages[key] = payload
        return payload
    }

    // MARK: Transcript metadata resolution

    func resolveTranscript(for episode: Episode) async -> EpisodeResolutionResult {
        // Already known from an RSS subscription or a previous resolution.
        if episode.hasRSSVTT {
            return EpisodeResolutionResult(episode: episode, feedFetched: true, errorMessage: nil)
        }
        if episode.transcriptURL == "" {
            if let official = episode.officialTranscriptURL,
               await Self.verifyTranscriptURL(official, session: session) {
                var updated = episode
                updated.transcriptURL = official
                updated.transcriptType = "text/vtt"
                updated.transcriptLanguage = "zh-CN"
                return EpisodeResolutionResult(episode: updated, feedFetched: true, errorMessage: nil)
            }
            return EpisodeResolutionResult(episode: episode, feedFetched: true, errorMessage: nil)
        }
        if episode.isTranscriptAvailabilityKnown {
            return EpisodeResolutionResult(episode: episode, feedFetched: true, errorMessage: nil)
        }
        let key = episode.episodeID.trimmed
        if key.isEmpty {
            return EpisodeResolutionResult(episode: episode, feedFetched: false, errorMessage: "这一期没有声湃单集 ID，无法解析 RSS")
        }
        if let cached = resolvedEpisodes[key] {
            return EpisodeResolutionResult(episode: merged(base: episode, resolved: cached), feedFetched: true, errorMessage: nil)
        }
        if let meta = metadata[key] {
            let updated = applying(meta: meta, to: episode)
            resolvedEpisodes[key] = updated
            return EpisodeResolutionResult(episode: updated, feedFetched: true, errorMessage: nil)
        }
        if let existing = inFlightResolutions[key] {
            let result = await existing.value
            return EpisodeResolutionResult(
                episode: merged(base: episode, resolved: result.episode),
                feedFetched: result.feedFetched,
                errorMessage: result.errorMessage
            )
        }

        let task = Task<EpisodeResolutionResult, Never> { [weak self] in
            guard let self else {
                return EpisodeResolutionResult(episode: episode, feedFetched: false, errorMessage: "解析器已释放")
            }
            return await self.performResolution(for: episode, key: key)
        }
        inFlightResolutions[key] = task
        let result = await task.value
        inFlightResolutions[key] = nil
        return result
    }

    private func performResolution(for episode: Episode, key: String) async -> EpisodeResolutionResult {
        var base = applyCachedMetadata(to: episode)
        var feedURLString = base.feedURL

        // Home-page episodes do not carry the RSS address; read it (and the full
        // public detail) from the wav.pub episode page on demand.
        if feedURLString == nil || feedURLString?.isEmpty == true {
            do {
                let detail = try await fetchDetail(episodeID: key)
                var enriched = detail.episode
                enriched.transcriptURL = enriched.transcriptURL ?? episode.transcriptURL
                enriched.feedURL = detail.feedURL ?? detail.rssURL
                enriched.rssGUID = enriched.rssGUID ?? episode.rssGUID
                enriched.wavpubGUID = enriched.wavpubGUID ?? episode.wavpubGUID
                enriched.podcastGUID = enriched.podcastGUID ?? episode.podcastGUID
                base = enriched
                feedURLString = enriched.feedURL
            } catch {
                return EpisodeResolutionResult(episode: base, feedFetched: false, errorMessage: "未能读取单集详情：\(error.localizedDescription)")
            }
        }

        // The on-device resolver normally returns the HEAD-verified official VTT.
        // If it did not (slug-based show), try the canonical
        // WavPub transcript URL derived from the episode's UUIDs before falling
        // back to fetching the original show RSS.
        if base.hasRSSVTT {
            return cacheOfficialResolution(base: base, key: key)
        }
        if let official = base.officialTranscriptURL,
           await Self.verifyTranscriptURL(official, session: session) {
            base.transcriptURL = official
            base.transcriptType = "text/vtt"
            base.transcriptLanguage = "zh-CN"
            return cacheOfficialResolution(base: base, key: key)
        }

        guard let feedURLString, let feedURL = URL(string: feedURLString) else {
            return EpisodeResolutionResult(episode: base, feedFetched: false, errorMessage: "这一期的页面没有提供 RSS 地址")
        }

        do {
            let show = try await FeedStore.loadShow(from: feedURL, session: session, timeout: 14)
            let matched = show.episodes.first { candidate in
                if let left = candidate.syncID, let right = episode.syncID, left == right { return true }
                if let guid = candidate.wavpubGUID, Episode.isUUID(guid), guid == episode.id { return true }
                if let guid = candidate.rssGUID, Episode.isUUID(guid), guid == episode.id { return true }
                if !candidate.audioURL.isEmpty, candidate.audioURL == episode.audioURL { return true }
                return candidate.title == episode.title
            }
            if let matched {
                base.wavpubGUID = matched.wavpubGUID ?? base.wavpubGUID
                base.podcastGUID = matched.podcastGUID ?? base.podcastGUID
            }
            var transcriptURL = matched?.transcriptURL ?? ""
            if !transcriptURL.isEmpty {
                base.transcriptType = matched?.transcriptType
                base.transcriptLanguage = matched?.transcriptLanguage
            } else if let official = matched?.officialTranscriptURL ?? base.officialTranscriptURL,
                      await Self.verifyTranscriptURL(official, session: session) {
                transcriptURL = official
                base.transcriptType = "text/vtt"
                base.transcriptLanguage = "zh-CN"
            }
            let meta = ResolvedMeta(
                feedURL: feedURLString,
                transcriptURL: transcriptURL,
                transcriptType: base.transcriptType,
                transcriptLanguage: base.transcriptLanguage,
                chaptersURL: matched?.chaptersURL,
                rssGUID: matched?.rssGUID ?? base.rssGUID,
                wavpubGUID: base.wavpubGUID,
                podcastGUID: base.podcastGUID,
                resolverVersion: Self.currentResolverVersion,
                resolvedAt: Date()
            )
            metadata[key] = meta
            saveMetadata()
            let updated = applying(meta: meta, to: base)
            resolvedEpisodes[key] = updated
            return EpisodeResolutionResult(episode: updated, feedFetched: true, errorMessage: nil)
        } catch {
            base.feedURL = feedURLString
            return EpisodeResolutionResult(episode: base, feedFetched: false, errorMessage: FeedStore.friendlyMessage(error))
        }
    }

    private func cacheOfficialResolution(base: Episode, key: String) -> EpisodeResolutionResult {
        let meta = ResolvedMeta(
            feedURL: base.feedURL,
            transcriptURL: base.transcriptURL ?? "",
            transcriptType: base.transcriptType ?? "text/vtt",
            transcriptLanguage: base.transcriptLanguage ?? "zh-CN",
            chaptersURL: base.chaptersURL,
            rssGUID: base.rssGUID,
            wavpubGUID: base.wavpubGUID,
            podcastGUID: base.podcastGUID,
            resolverVersion: Self.currentResolverVersion,
            resolvedAt: Date()
        )
        metadata[key] = meta
        saveMetadata()
        let updated = applying(meta: meta, to: base)
        resolvedEpisodes[key] = updated
        return EpisodeResolutionResult(episode: updated, feedFetched: true, errorMessage: nil)
    }

    private static func verifyTranscriptURL(_ raw: String, session: URLSession) async -> Bool {
        guard let url = URL(string: raw) else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 10
        request.setValue("WavPubCompanion/0.1 (iOS podcast client)", forHTTPHeaderField: "User-Agent")
        request.setValue("text/vtt,*/*", forHTTPHeaderField: "Accept")
        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return false }
            let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            return contentType.contains("text/vtt")
        } catch {
            return false
        }
    }

    // MARK: Persistence

    private static var cacheFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WavPub", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("episode-meta.json")
    }

    private func loadMetadata() {
        guard let data = try? Data(contentsOf: Self.cacheFileURL),
              let decoded = try? JSONDecoder().decode([String: ResolvedMeta].self, from: data) else { return }
        // Old builds cached false negatives (empty transcriptURL) after the
        // original RSS returned 403 or simply lacked a transcript tag. Drop
        // those entries once so they are re-resolved with the official URL.
        metadata = decoded.filter { _, meta in
            if let version = meta.resolverVersion, version >= Self.currentResolverVersion { return true }
            return !meta.transcriptURL.isEmpty
        }
        if metadata.count != decoded.count { saveMetadata() }
    }

    private func saveMetadata() {
        guard let data = try? JSONEncoder().encode(metadata) else { return }
        try? data.write(to: Self.cacheFileURL, options: .atomic)
    }
}
