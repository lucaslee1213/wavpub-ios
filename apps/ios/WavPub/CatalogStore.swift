import Foundation

@MainActor
final class CatalogStore: ObservableObject {
    @Published var home: HomePayload?
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var sourceLabel = "内置快照"

    init() {
        let cached = Self.loadDiskSnapshot()
        let initial = cached ?? Self.loadFallback()
        home = initial
        sourceLabel = cached == nil ? "内置快照" : "上次同步"
        WavPubCatalogService.shared.seedHomeSnapshot(initial)
    }

    static func loadFallback() -> HomePayload? {
        guard let data = FallbackHome.json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(HomePayload.self, from: data)
    }

    func refresh(force: Bool = false) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let payload = try await WavPubCatalogService.shared.fetchHome(force: force)
            home = payload
            sourceLabel = "实时声湃"
            WavPubCatalogService.shared.seedHomeSnapshot(payload)
            let cacheURL = Self.cacheFileURL
            Task.detached(priority: .utility) {
                if let encoded = try? JSONEncoder().encode(payload) {
                    try? encoded.write(to: cacheURL, options: .atomic)
                }
            }
        } catch {
            let cached = await Task.detached(priority: .userInitiated) { Self.loadDiskSnapshot() }.value
            if let cached {
                home = cached
                sourceLabel = "上次同步"
                WavPubCatalogService.shared.seedHomeSnapshot(cached)
            } else if home == nil {
                home = Self.loadFallback()
                WavPubCatalogService.shared.seedHomeSnapshot(home)
            }
            errorMessage = "无法连接声湃，正在显示已缓存的内容"
        }
    }

    private nonisolated static var cacheFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WavPub", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("home-cache.json")
    }

    private nonisolated static func loadDiskSnapshot() -> HomePayload? {
        guard let data = try? Data(contentsOf: cacheFileURL) else { return nil }
        return try? JSONDecoder().decode(HomePayload.self, from: data)
    }

    /// Episodes currently known from the home payload, de-duplicated by cache key.
    var allEpisodes: [Episode] {
        guard let home else { return [] }
        var seen = Set<String>()
        var result: [Episode] = []
        func append(_ episode: Episode?) {
            guard let episode, seen.insert(episode.cacheKey).inserted else { return }
            result.append(episode)
        }
        append(home.hero)
        home.discover.forEach { append($0) }
        home.radarFirst?.moments.forEach { append($0.episode) }
        home.adv.forEach { append($0) }
        home.latest.forEach { append($0) }
        return result
    }

    func episodes(in category: PodcastCategory) -> [Episode] {
        allEpisodes.filter { episode in
            guard let code = episode.categoryCode else { return false }
            return code == category.code || code.hasPrefix(category.code)
        }
    }

    var brandDetails: [String: BrandDetail] {
        guard let first = home?.radarFirst else { return [:] }
        return [first.id: first]
    }
}
