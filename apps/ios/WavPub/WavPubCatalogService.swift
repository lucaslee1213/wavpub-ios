import Foundation

private struct WavPubTimedValue<Value> {
    let value: Value
    let fetchedAt: Date
}

private struct WavPubSearchCacheEntry: Codable {
    let key: String
    let payload: SearchPayload
    let fetchedAt: Date
}

/// Direct on-device client for wav.pub's public pages and website APIs.
///
/// The app has no companion server: home, episode detail, search, categories,
/// podcasts and brands are fetched from wav.pub and mapped locally. Caching,
/// request coalescing and search rate-limit protection live in this process.
@MainActor
final class WavPubCatalogService {
    static let shared = WavPubCatalogService()

    private static let userAgent = "WavPubCompanion/0.1 (iOS podcast client)"
    private static let homeURL = URL(string: "https://wav.pub/")!
    private static let searchURL = URL(string: "https://wav.pub/api/pub/search")!
    private static let categoryURL = URL(string: "https://wav.pub/api/pub/category")!

    private static let homeTTL: TimeInterval = 15 * 60
    private static let detailTTL: TimeInterval = 10 * 60
    private static let searchTTL: TimeInterval = 30 * 60
    private static let searchCacheMaxAge: TimeInterval = 7 * 24 * 60 * 60
    private static let searchCacheMaxEntries = 200
    private static let searchMinInterval: TimeInterval = 2
    private static let searchBaseRetry: Int = 30
    private static let searchMaxRetry: Int = 5 * 60

    private let session: URLSession

    private var homeCache: WavPubTimedValue<HomePayload>?
    private var seededHome: HomePayload?
    private var homeInflight: Task<HomePayload, Error>?

    private var detailCache: [String: WavPubTimedValue<EpisodeDetailPayload>] = [:]
    private var detailInflight: [String: Task<EpisodeDetailPayload, Error>] = [:]
    private var transcriptCache: [String: WavPubTimedValue<String?>] = [:]

    private var podcastCache: [String: WavPubTimedValue<PodcastPagePayload>] = [:]
    private var podcastInflight: [String: Task<PodcastPagePayload, Error>] = [:]
    private var brandCache: [String: WavPubTimedValue<BrandPagePayload>] = [:]
    private var brandInflight: [String: Task<BrandPagePayload, Error>] = [:]
    private var categoryCache: [String: WavPubTimedValue<CategoryPagePayload>] = [:]
    private var categoryInflight: [String: Task<CategoryPagePayload, Error>] = [:]

    private var searchCache: [String: WavPubTimedValue<SearchPayload>] = [:]
    private var searchInflight: [String: Task<SearchPayload, Error>] = [:]
    private var searchCacheLoadAttempted = false
    private var searchPersistTask: Task<Void, Never>?

    private var searchBusy = false
    private var searchWaiters: [CheckedContinuation<Void, Never>] = []
    private var lastSearchStartedAt = Date.distantPast
    private var searchCooldownUntil: Date?
    private var searchRateLimitStrikes = 0

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        session = URLSession(configuration: config)
    }

    // MARK: Home

    func seedHomeSnapshot(_ home: HomePayload?) {
        seededHome = home
    }

    func fetchHome(force: Bool = false) async throws -> HomePayload {
        if !force, let cached = homeCache,
           Date().timeIntervalSince(cached.fetchedAt) < Self.homeTTL {
            return cached.value
        }
        if let existing = homeInflight {
            return try await existing.value
        }

        let task = Task { [weak self] in
            guard let self else {
                throw WavPubCatalogError.network("声湃请求已取消")
            }
            let html = try await self.fetchHTML(Self.homeURL, referer: "https://wav.pub/")
            let payload = try await Task.detached(priority: .userInitiated) {
                try Self.parseHome(html)
            }.value
            self.homeCache = WavPubTimedValue(value: payload, fetchedAt: Date())
            self.seededHome = payload
            return payload
        }
        homeInflight = task
        defer { homeInflight = nil }
        return try await task.value
    }

    private nonisolated static func parseHome(_ html: String) throws -> HomePayload {
        let root = try WavPubCatalogMapper.decodeNuxtRoot(html: html)
        return try WavPubCatalogMapper.mapHomePayload(root)
    }

    // MARK: Episode detail

    func fetchEpisodeDetail(_ episodeID: String, force: Bool = false) async throws -> EpisodeDetailPayload {
        guard let safe = Self.safeIdentifier(episodeID) else {
            throw WavPubCatalogError.invalidPayload("单集 ID 无效")
        }
        if !force, let cached = detailCache[safe],
           Date().timeIntervalSince(cached.fetchedAt) < Self.detailTTL {
            return cached.value
        }
        if let existing = detailInflight[safe] {
            return try await existing.value
        }

        let task = Task { [weak self] in
            guard let self else {
                throw WavPubCatalogError.network("声湃请求已取消")
            }
            let url = URL(string: "https://wav.pub/e/\(safe)")!
            let html = try await self.fetchHTML(url, referer: "https://wav.pub/e/\(safe)")
            let root = try WavPubCatalogMapper.decodeNuxtRoot(html: html)
            let page = try WavPubCatalogMapper.pickEpisodePage(root)
            let transcriptURL = await self.resolveOfficialTranscript(page: page)
            let payload = try WavPubCatalogMapper.mapEpisodeDetail(page, transcriptURL: transcriptURL)
            self.detailCache[safe] = WavPubTimedValue(value: payload, fetchedAt: Date())
            return payload
        }
        detailInflight[safe] = task
        defer { detailInflight[safe] = nil }
        return try await task.value
    }

    private func resolveOfficialTranscript(page: [String: Any]) async -> String? {
        guard let rawEpisode = page["episode"] as? [String: Any],
              let podcast = page["podcast"] as? [String: Any],
              let episodeUUID = Self.nonEmptyString(rawEpisode["id"]),
              let podcastUUID = Self.nonEmptyString(podcast["pub_id"]),
              UUID(uuidString: episodeUUID) != nil,
              UUID(uuidString: podcastUUID) != nil else {
            return nil
        }

        let key = "\(podcastUUID)/\(episodeUUID)"
        if let cached = transcriptCache[key],
           Date().timeIntervalSince(cached.fetchedAt) < Self.detailTTL {
            return cached.value
        }

        let candidate = "https://wav.pub/feed/\(podcastUUID)/transcripts/\(episodeUUID).vtt"
        var resolved: String?
        if let url = URL(string: candidate) {
            var request = URLRequest(url: url)
            request.httpMethod = "HEAD"
            request.timeoutInterval = 10
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("text/vtt,*/*", forHTTPHeaderField: "Accept")
            if let (_, response) = try? await session.data(for: request),
               let http = response as? HTTPURLResponse,
               (200..<300).contains(http.statusCode) {
                let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
                if contentType.contains("text/vtt") {
                    resolved = candidate
                }
            }
        }
        transcriptCache[key] = WavPubTimedValue(value: resolved, fetchedAt: Date())
        trimCache(&transcriptCache, limit: 1000)
        return resolved
    }

    // MARK: Categories

    func fetchCategoryPage(
        cat1: String,
        cat2: String? = nil,
        page: Int = 1,
        force: Bool = false
    ) async throws -> CategoryPagePayload {
        guard let safeCat1 = Self.categoryCode(cat1, maxLength: 10) else {
            throw WavPubCatalogError.invalidPayload("分类代码无效")
        }
        let rawCat2 = (cat2 ?? "").trimmed
        let safeCat2: String
        if rawCat2.isEmpty {
            safeCat2 = ""
        } else if let normalized = Self.categoryCode(rawCat2, maxLength: 12) {
            safeCat2 = normalized
        } else {
            throw WavPubCatalogError.invalidPayload("子分类代码无效")
        }
        let safePage = max(1, min(500, page))
        let key = "\(safeCat1):\(safeCat2):\(safePage)"

        if !force, let cached = categoryCache[key],
           Date().timeIntervalSince(cached.fetchedAt) < Self.detailTTL {
            return cached.value
        }
        if let existing = categoryInflight[key] {
            return try await existing.value
        }

        let task = Task { [weak self] in
            guard let self else {
                throw WavPubCatalogError.network("声湃请求已取消")
            }
            var components = URLComponents(url: Self.categoryURL, resolvingAgainstBaseURL: false)!
            components.queryItems = [
                URLQueryItem(name: "cat1", value: safeCat1),
                URLQueryItem(name: "cat2", value: safeCat2),
                URLQueryItem(name: "page", value: String(safePage)),
            ]
            guard let url = components.url else {
                throw WavPubCatalogError.invalidURL
            }
            let referer = safeCat2.isEmpty
                ? "https://wav.pub/c/\(safeCat1)?page=\(safePage)"
                : "https://wav.pub/c/\(safeCat1)/\(safeCat2)?page=\(safePage)"
            let data = try await self.fetchJSON(url, referer: referer)
            guard let raw = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw WavPubCatalogError.invalidPayload("分类数据格式异常")
            }
            let payload = WavPubCatalogMapper.mapCategoryPayload(
                raw,
                cat1: safeCat1,
                cat2: safeCat2,
                page: safePage
            )
            self.categoryCache[key] = WavPubTimedValue(value: payload, fetchedAt: Date())
            self.trimCache(&self.categoryCache, limit: 400)
            return payload
        }
        categoryInflight[key] = task
        defer { categoryInflight[key] = nil }
        return try await task.value
    }

    // MARK: Podcast and brand pages

    func fetchPodcastPage(showID: String, force: Bool = false) async throws -> PodcastPagePayload {
        guard let safe = Self.safeIdentifier(showID) else {
            throw WavPubCatalogError.invalidPayload("节目 ID 无效")
        }
        if !force, let cached = podcastCache[safe],
           Date().timeIntervalSince(cached.fetchedAt) < Self.detailTTL {
            return cached.value
        }
        if let existing = podcastInflight[safe] {
            return try await existing.value
        }

        let task = Task { [weak self] in
            guard let self else {
                throw WavPubCatalogError.network("声湃请求已取消")
            }
            let url = URL(string: "https://wav.pub/p/\(safe)")!
            let html = try await self.fetchHTML(url, referer: "https://wav.pub/p/\(safe)")
            let root = try WavPubCatalogMapper.decodeNuxtRoot(html: html)
            let payload = try WavPubCatalogMapper.mapShowPage(root, requestedId: safe)
            self.podcastCache[safe] = WavPubTimedValue(value: payload, fetchedAt: Date())
            self.trimCache(&self.podcastCache, limit: 200)
            return payload
        }
        podcastInflight[safe] = task
        defer { podcastInflight[safe] = nil }
        return try await task.value
    }

    func fetchBrandPage(brandID: String, force: Bool = false) async throws -> BrandPagePayload {
        guard let safe = Self.safeIdentifier(brandID) else {
            throw WavPubCatalogError.invalidPayload("品牌 ID 无效")
        }
        if !force, let cached = brandCache[safe],
           Date().timeIntervalSince(cached.fetchedAt) < Self.detailTTL {
            return cached.value
        }
        if let existing = brandInflight[safe] {
            return try await existing.value
        }

        let task = Task { [weak self] in
            guard let self else {
                throw WavPubCatalogError.network("声湃请求已取消")
            }
            let url = URL(string: "https://wav.pub/brands/\(safe)")!
            let html = try await self.fetchHTML(url, referer: "https://wav.pub/brands/\(safe)")
            let root = try WavPubCatalogMapper.decodeNuxtRoot(html: html)
            let payload = try WavPubCatalogMapper.mapBrandPage(root, requestedId: safe)
            self.brandCache[safe] = WavPubTimedValue(value: payload, fetchedAt: Date())
            self.trimCache(&self.brandCache, limit: 200)
            return payload
        }
        brandInflight[safe] = task
        defer { brandInflight[safe] = nil }
        return try await task.value
    }

    // MARK: Search

    func search(_ request: SearchRequest) async throws -> SearchPayload {
        await loadSearchCacheIfNeeded()
        let query = request.q.trimmed
        guard !query.isEmpty else {
            throw WavPubCatalogError.invalidPayload("请输入想搜索的内容")
        }
        let canonical = SearchRequest(
            q: query,
            maxdur: request.maxdur,
            mindur: request.mindur,
            cat: request.cat?.trimmed.isEmpty == true ? nil : request.cat
        )
        let key = canonical.cacheKey
        if let cached = searchCache[key],
           Date().timeIntervalSince(cached.fetchedAt) < Self.searchTTL {
            return withSearchMeta(cached.value, stale: false, localFallback: false, retryAfter: nil, notice: nil)
        }
        if let existing = searchInflight[key] {
            return try await existing.value
        }
        if isSearchCoolingDown,
           let degraded = degradedSearchResult(
               for: canonical,
               staleNotice: "声湃搜索暂时限流，当前显示缓存结果。",
               fallbackNotice: "声湃搜索暂时限流，先显示本地首页快照中的匹配结果；稍后会自动恢复完整搜索。"
           ) {
            return degraded
        }

        let task = Task { [weak self] in
            guard let self else {
                throw WavPubCatalogError.network("搜索服务已释放")
            }
            return try await self.performSearch(canonical, key: key)
        }
        searchInflight[key] = task
        defer { searchInflight[key] = nil }
        return try await task.value
    }

    private func performSearch(_ request: SearchRequest, key: String) async throws -> SearchPayload {
        await acquireSearchSlot()
        defer { releaseSearchSlot() }

        if let cached = searchCache[key],
           Date().timeIntervalSince(cached.fetchedAt) < Self.searchTTL {
            return withSearchMeta(cached.value, stale: false, localFallback: false, retryAfter: nil, notice: nil)
        }
        if isSearchCoolingDown,
           let degraded = degradedSearchResult(
               for: request,
               staleNotice: "声湃搜索暂时限流，当前显示缓存结果。",
               fallbackNotice: "声湃搜索暂时限流，先显示本地首页快照中的匹配结果；稍后会自动恢复完整搜索。"
           ) {
            return degraded
        }

        guard var components = URLComponents(url: Self.searchURL, resolvingAgainstBaseURL: false) else {
            throw WavPubCatalogError.invalidURL
        }
        var items = [URLQueryItem(name: "q", value: request.q)]
        if let maxdur = request.maxdur {
            items.append(URLQueryItem(name: "maxdur", value: String(maxdur)))
        }
        if let mindur = request.mindur {
            items.append(URLQueryItem(name: "mindur", value: String(mindur)))
        }
        if let cat = request.cat, !cat.isEmpty {
            items.append(URLQueryItem(name: "cat", value: cat))
        }
        components.queryItems = items
        guard let url = components.url else {
            throw WavPubCatalogError.invalidURL
        }
        let query = components.percentEncodedQuery ?? ""
        let referer = "https://wav.pub/search?\(query)"

        do {
            var urlRequest = URLRequest(url: url)
            urlRequest.timeoutInterval = 20
            urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
            urlRequest.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
            urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
            urlRequest.setValue(referer, forHTTPHeaderField: "Referer")
            let (data, response) = try await session.data(for: urlRequest)
            guard let http = response as? HTTPURLResponse else {
                throw WavPubCatalogError.network("声湃搜索返回异常")
            }

            if http.statusCode == 429 {
                let info = Self.searchErrorInfo(data)
                let headerRetry = Int(http.value(forHTTPHeaderField: "Retry-After") ?? "")
                rememberSearchRateLimit(upstreamRetryAfter: info.retryAfter ?? headerRetry)
                if let degraded = degradedSearchResult(
                    for: request,
                    staleNotice: "声湃搜索暂时限流，当前显示缓存结果。",
                    fallbackNotice: "声湃搜索暂时限流，先显示本地首页快照中的匹配结果；稍后会自动恢复完整搜索。"
                ) {
                    return degraded
                }
                throw WavPubCatalogError.rateLimited(
                    retryAfter: cooldownSeconds(),
                    message: info.message ?? "声湃搜索请求太频繁，请稍后再试"
                )
            }

            guard (200..<300).contains(http.statusCode) else {
                let info = Self.searchErrorInfo(data)
                if let degraded = degradedSearchResult(
                    for: request,
                    staleNotice: "声湃搜索暂时不可用，当前显示缓存结果。",
                    fallbackNotice: "声湃搜索暂时不可用，先显示本地首页快照中的匹配结果。"
                ) {
                    return degraded
                }
                throw WavPubCatalogError.http(
                    http.statusCode,
                    info.message ?? "声湃搜索暂时不可用（HTTP \(http.statusCode)）"
                )
            }

            let raw = try JSONSerialization.jsonObject(with: data)
            let mapped = try WavPubCatalogMapper.mapSearchPayload(raw, query: request.q)
            clearSearchRateLimit()
            let entry = WavPubTimedValue(value: mapped, fetchedAt: Date())
            searchCache[key] = entry
            trimSearchCache()
            scheduleSearchCachePersist()
            return withSearchMeta(mapped, stale: false, localFallback: false, retryAfter: nil, notice: nil)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw error
        } catch let error as WavPubCatalogError {
            if let degraded = degradedSearchResult(
                for: request,
                staleNotice: "声湃搜索连接失败，当前显示缓存结果。",
                fallbackNotice: "声湃搜索连接失败，先显示本地首页快照中的匹配结果。"
            ) {
                return degraded
            }
            throw error
        } catch {
            if let degraded = degradedSearchResult(
                for: request,
                staleNotice: "声湃搜索连接失败，当前显示缓存结果。",
                fallbackNotice: "声湃搜索连接失败，先显示本地首页快照中的匹配结果。"
            ) {
                return degraded
            }
            throw WavPubCatalogError.network(error.localizedDescription)
        }
    }

    private func degradedSearchResult(
        for request: SearchRequest,
        staleNotice: String,
        fallbackNotice: String
    ) -> SearchPayload? {
        let key = request.cacheKey
        if let cached = searchCache[key] {
            return withSearchMeta(
                cached.value,
                stale: true,
                localFallback: false,
                retryAfter: cooldownSecondsOrNil(),
                notice: staleNotice
            )
        }
        return localSearchFallback(request, notice: fallbackNotice)
    }

    private func localSearchFallback(_ request: SearchRequest, notice: String) -> SearchPayload? {
        guard let home = homeCache?.value ?? seededHome else { return nil }
        let query = Self.normalizeSearchText(request.q)
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let maxdur = request.maxdur ?? 0
        let mindur = request.mindur ?? 0
        let cat = request.cat ?? ""

        var candidates: [Episode] = []
        var seen = Set<String>()
        func append(_ episode: Episode?) {
            guard let episode else { return }
            let identity = episode.episodeID.isEmpty ? episode.id : episode.episodeID
            guard !identity.isEmpty, seen.insert(identity).inserted else { return }
            candidates.append(episode)
        }
        append(home.hero)
        home.discover.forEach { append($0) }
        home.adv.forEach { append($0) }
        home.latest.forEach { append($0) }
        home.radarFirst?.moments.forEach { append($0.episode) }

        let matched = candidates.compactMap { episode -> (episode: Episode, score: Int)? in
            let score = Self.searchEpisodeScore(episode, query: query, terms: terms)
            guard score > 0 else { return nil }
            if maxdur > 0, episode.durationSec > maxdur { return nil }
            if mindur > 0, episode.durationSec < mindur { return nil }
            if !cat.isEmpty, !(episode.categoryCode ?? "").hasPrefix(cat) { return nil }
            return (episode, score)
        }.sorted { left, right in
            if left.score != right.score { return left.score > right.score }
            return left.episode.pubDate > right.episode.pubDate
        }

        var podcastGroups: [String: (episode: Episode, count: Int, score: Int)] = [:]
        var facetGroups: [String: (code: String, name: String, count: Int)] = [:]
        for item in matched {
            let episode = item.episode
            let showKey = episode.showID.isEmpty ? episode.showTitle : episode.showID
            if !showKey.isEmpty {
                if var existing = podcastGroups[showKey] {
                    existing.count += 1
                    existing.score = max(existing.score, item.score)
                    podcastGroups[showKey] = existing
                } else {
                    podcastGroups[showKey] = (episode, 1, item.score)
                }
            }
            let episodeCode = episode.categoryCode ?? ""
            if episodeCode.count >= 4 {
                let topCode = String(episodeCode.prefix(4))
                if var existing = facetGroups[topCode] {
                    existing.count += 1
                    facetGroups[topCode] = existing
                } else {
                    let categoryName = home.categories.first { $0.code == topCode }?.name
                        ?? episode.categoryName
                        ?? topCode
                    facetGroups[topCode] = (topCode, categoryName, 1)
                }
            }
        }

        let podcasts = podcastGroups.values
            .sorted { left, right in
                if left.score != right.score { return left.score > right.score }
                return left.episode.title < right.episode.title
            }
            .prefix(6)
            .map { group -> SearchPodcast in
                let episode = group.episode
                let line = "\(episode.categoryName ?? "首页快照") · 首页快照 \(group.count) 期"
                return SearchPodcast(
                    pubID: episode.showID,
                    title: episode.showTitle.isEmpty ? "未命名节目" : episode.showTitle,
                    url: episode.showPath,
                    cover: episode.cover,
                    initial: episode.initial.isEmpty ? "播" : episode.initial,
                    tint: episode.tint.isEmpty ? "a" : episode.tint,
                    line: line,
                    episodes: group.count
                )
            }

        let facets = facetGroups.values
            .sorted { left, right in
                if left.count != right.count { return left.count > right.count }
                return left.code < right.code
            }
            .prefix(8)
            .map { SearchFacet(code: $0.code, name: $0.name, count: $0.count) }

        let rephrase = home.searchChips
            .filter { Self.normalizeSearchText($0) != query }
            .prefix(4)
            .map { $0 }

        return SearchPayload(
            q: request.q,
            query: request.q,
            degraded: true,
            brand: nil,
            facets: Array(facets),
            podcasts: Array(podcasts),
            episodes: matched.prefix(40).map(\.episode),
            rephrase: Array(rephrase),
            stale: true,
            localFallback: true,
            retryAfter: cooldownSecondsOrNil(),
            notice: notice,
            fetchedAt: Self.isoNow()
        )
    }

    private nonisolated static func searchEpisodeScore(
        _ episode: Episode,
        query: String,
        terms: [String]
    ) -> Int {
        let title = normalizeSearchText(episode.title)
        let show = normalizeSearchText(episode.showTitle)
        let category = normalizeSearchText(episode.categoryName ?? "")
        let description = normalizeSearchText(episode.why)
        let facts = normalizeSearchText(episode.facts.map(\.text).joined(separator: " "))
        let combined = [title, show, category, description, facts].joined(separator: " ")
        if !combined.contains(query) {
            let matchedTerms = terms.filter { combined.contains($0) }.count
            if terms.isEmpty || matchedTerms == 0 { return 0 }
        }

        var score = 0
        if title.contains(query) { score += 120 }
        if show.contains(query) { score += 60 }
        if category.contains(query) { score += 40 }
        if description.contains(query) { score += 24 }
        if facts.contains(query) { score += 18 }
        for term in terms {
            if title.contains(term) { score += 30 }
            if show.contains(term) { score += 20 }
            if category.contains(term) { score += 12 }
            if description.contains(term) { score += 8 }
            if facts.contains(term) { score += 6 }
        }
        return score
    }

    private nonisolated static func normalizeSearchText(_ value: String) -> String {
        value.lowercased()
    }

    // MARK: Search throttling and persistence

    private var isSearchCoolingDown: Bool {
        guard let until = searchCooldownUntil else { return false }
        return Date() < until
    }

    private func cooldownSeconds() -> Int {
        guard let until = searchCooldownUntil else { return 0 }
        return max(0, Int(ceil(until.timeIntervalSinceNow)))
    }

    private func cooldownSecondsOrNil() -> Int? {
        let seconds = cooldownSeconds()
        return seconds > 0 ? seconds : nil
    }

    private func rememberSearchRateLimit(upstreamRetryAfter: Int?) {
        searchRateLimitStrikes = min(searchRateLimitStrikes + 1, 4)
        let baseSeconds = max(1, upstreamRetryAfter ?? Self.searchBaseRetry)
        let multiplier = 1 << max(0, searchRateLimitStrikes - 1)
        let delay = min(Self.searchMaxRetry, baseSeconds * multiplier)
        let until = Date().addingTimeInterval(TimeInterval(delay))
        searchCooldownUntil = max(searchCooldownUntil ?? .distantPast, until)
    }

    private func clearSearchRateLimit() {
        searchRateLimitStrikes = 0
        searchCooldownUntil = nil
    }

    private func acquireSearchSlot() async {
        while true {
            if !searchBusy {
                searchBusy = true
                let elapsed = Date().timeIntervalSince(lastSearchStartedAt)
                let wait = Self.searchMinInterval - elapsed
                if wait > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                }
                lastSearchStartedAt = Date()
                return
            }
            await withCheckedContinuation { continuation in
                searchWaiters.append(continuation)
            }
        }
    }

    private func releaseSearchSlot() {
        searchBusy = false
        guard !searchWaiters.isEmpty else { return }
        let next = searchWaiters.removeFirst()
        next.resume()
    }

    private func loadSearchCacheIfNeeded() async {
        guard !searchCacheLoadAttempted else { return }
        searchCacheLoadAttempted = true
        let fileURL = Self.searchCacheFileURL
        let maxAge = Self.searchCacheMaxAge
        let entries: [WavPubSearchCacheEntry] = await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: fileURL),
                  let decoded = try? JSONDecoder().decode([WavPubSearchCacheEntry].self, from: data) else {
                return []
            }
            let cutoff = Date().addingTimeInterval(-maxAge)
            return decoded.filter { $0.fetchedAt >= cutoff }
        }.value
        for entry in entries {
            searchCache[entry.key] = WavPubTimedValue(value: entry.payload, fetchedAt: entry.fetchedAt)
        }
        trimSearchCache()
    }

    private func trimSearchCache() {
        guard searchCache.count > Self.searchCacheMaxEntries else { return }
        let removeCount = searchCache.count - Self.searchCacheMaxEntries
        let oldest = searchCache
            .sorted { $0.value.fetchedAt < $1.value.fetchedAt }
            .prefix(removeCount)
            .map(\.key)
        for key in oldest {
            searchCache.removeValue(forKey: key)
        }
    }

    private func scheduleSearchCachePersist() {
        guard searchPersistTask == nil else { return }
        let entries = searchCache
            .map { WavPubSearchCacheEntry(key: $0.key, payload: $0.value.value, fetchedAt: $0.value.fetchedAt) }
            .sorted { $0.fetchedAt > $1.fetchedAt }
            .prefix(Self.searchCacheMaxEntries)
            .map { $0 }
        let fileURL = Self.searchCacheFileURL
        searchPersistTask = Task { [weak self] in
            await Task.detached(priority: .utility) {
                guard let data = try? JSONEncoder().encode(entries) else { return }
                try? data.write(to: fileURL, options: .atomic)
            }.value
            self?.searchPersistTask = nil
        }
    }

    private static var searchCacheFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WavPub", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("search-cache.json")
    }

    private func withSearchMeta(
        _ payload: SearchPayload,
        stale: Bool,
        localFallback: Bool,
        retryAfter: Int?,
        notice: String?
    ) -> SearchPayload {
        SearchPayload(
            q: payload.q,
            query: payload.query,
            degraded: payload.degraded,
            brand: payload.brand,
            facets: payload.facets,
            podcasts: payload.podcasts,
            episodes: payload.episodes,
            rephrase: payload.rephrase,
            stale: stale,
            localFallback: localFallback,
            retryAfter: retryAfter,
            notice: notice,
            fetchedAt: payload.fetchedAt ?? Self.isoNow()
        )
    }

    // MARK: HTTP and helpers

    private func fetchHTML(_ url: URL, referer: String) async throws -> String {
        let data = try await fetchData(url, accept: "text/html,application/xhtml+xml", referer: referer)
        guard let html = String(data: data, encoding: .utf8) else {
            throw WavPubCatalogError.invalidPayload("声湃页面编码异常")
        }
        return html
    }

    private func fetchJSON(_ url: URL, referer: String) async throws -> Data {
        try await fetchData(url, accept: "application/json", referer: referer)
    }

    private func fetchData(_ url: URL, accept: String, referer: String) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw WavPubCatalogError.network("声湃返回异常")
            }
            guard (200..<300).contains(http.statusCode) else {
                throw WavPubCatalogError.http(http.statusCode, "声湃返回 HTTP \(http.statusCode)")
            }
            return data
        } catch let error as WavPubCatalogError {
            throw error
        } catch let error as URLError {
            throw WavPubCatalogError.network(Self.friendlyNetworkMessage(error))
        } catch {
            throw WavPubCatalogError.network(error.localizedDescription)
        }
    }

    private nonisolated static func friendlyNetworkMessage(_ error: URLError) -> String {
        switch error.code {
        case .timedOut:
            return "请求超时，请检查网络后重试"
        case .notConnectedToInternet:
            return "当前没有网络连接"
        case .cannotFindHost, .cannotConnectToHost, .networkConnectionLost:
            return "无法连接声湃，请稍后重试"
        default:
            return error.localizedDescription
        }
    }

    private nonisolated static func safeIdentifier(_ raw: String) -> String? {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")
        let safe = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).filter { allowed.contains($0) })
        return safe.isEmpty ? nil : safe
    }

    private nonisolated static func categoryCode(_ raw: String, maxLength: Int) -> String? {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        let code = raw.uppercased().filter { allowed.contains($0) }
        guard code.count >= 2, code.count <= maxLength else { return nil }
        return code
    }

    private nonisolated static func nonEmptyString(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private nonisolated static func isoNow() -> String {
        ISO8601DateFormatter().string(from: Date())
    }

    private static func searchErrorInfo(_ data: Data) -> (message: String?, retryAfter: Int?) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, nil)
        }
        let message = (json["message"] as? String) ?? (json["error"] as? String)
        let retry = (json["retryAfter"] as? NSNumber)?.intValue ?? Int(json["retryAfter"] as? String ?? "")
        return (message, retry)
    }

    private func trimCache<Value>(_ cache: inout [String: WavPubTimedValue<Value>], limit: Int) {
        guard cache.count > limit else { return }
        let removeCount = cache.count - limit
        let oldest = cache
            .sorted { $0.value.fetchedAt < $1.value.fetchedAt }
            .prefix(removeCount)
            .map(\.key)
        for key in oldest {
            cache.removeValue(forKey: key)
        }
    }
}
