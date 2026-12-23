import Foundation

// MARK: - Catalog DTOs

struct HomePayload: Codable {
    let generatedAt: String?
    let siteGeneratedAt: String?
    let greeting: String
    let batchLabel: String
    let searchChips: [String]
    let hero: Episode?
    let discover: [Episode]
    let categories: [PodcastCategory]
    let brands: [Brand]
    let radarFirst: BrandDetail?
    let adv: [Episode]
    let latest: [Episode]
    let how: HowSection
    let claim: ClaimBand
}

struct PodcastCategory: Codable, Identifiable, Hashable {
    var id: String { code }
    let code: String
    let name: String
    let count: Int
    let url: String
}

struct Brand: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let episodes: Int
    let mentions: Int
    let ads: Int
    let url: String
}

struct BrandDetail: Codable, Hashable {
    let id: String
    let name: String
    let url: String
    let sub: String
    let moments: [BrandMoment]
}

struct BrandMoment: Codable, Hashable, Identifiable {
    var id: String { "\(episode?.id ?? "")-\(atText)-\(text)" }
    let kind: String
    let text: String
    let tag: String
    let atText: String
    let episode: Episode?
}

struct HowSection: Codable, Hashable {
    let intro: String
    let steps: [HowStep]
}

struct HowStep: Codable, Hashable, Identifiable {
    var id: String { number }
    let number: String
    let title: String
    let body: String
}

struct ClaimBand: Codable, Hashable {
    let title: String
    let body: String
    let url: String
}

struct EpisodeFact: Codable, Hashable {
    let kind: String
    let text: String
}

struct Episode: Codable, Hashable, Identifiable {
    let id: String
    let episodeID: String
    let title: String
    let showID: String
    let showTitle: String
    let showPath: String
    let path: String
    let dateText: String
    let dateFull: String
    let pubDate: String
    let durationSec: Int
    let durationText: String
    let cover: String?
    let initial: String
    let tint: String
    let audioURL: String
    var platformLabel: String
    var platformURL: String
    let why: String
    let categoryCode: String?
    let categoryName: String?
    let categoryPath: String?
    let facts: [EpisodeFact]
    let palette: [String]?

    // Added when an episode comes from an RSS feed or a resolved feed.
    /// VTT URL from RSS metadata.
    /// - non-empty: known remote transcript
    /// - empty string: RSS was checked and has no transcript (local fallback)
    /// - nil: not checked yet (e.g. an episode opened from the wav.pub home page);
    ///   the app resolves its RSS on playback without requiring a subscription.
    var transcriptURL: String?
    var transcriptType: String?
    var transcriptLanguage: String?
    var chaptersURL: String?
    var feedURL: String?
    var rssGUID: String?
    /// Podcasting 2.0 / WavPub GUIDs kept separately from the RSS <guid>, which
    /// can be an opaque platform id (e.g. ximalaya track ids).
    var wavpubGUID: String?
    var podcastGUID: String?
    var notesHTML: String?

    /// Stable identity for cache, downloads, progress and transcripts.
    var cacheKey: String {
        episodeID.isEmpty ? "rss-\(id)" : episodeID
    }

    var hasRSSChapters: Bool { chaptersURL != nil }

    /// True only when a real remote VTT/SRT transcript URL is known.
    var hasRSSVTT: Bool {
        guard let transcriptURL else { return false }
        return !transcriptURL.isEmpty
    }

    /// True when the RSS transcript availability has already been checked.
    var isTranscriptAvailabilityKnown: Bool { transcriptURL != nil }

    /// Episode id used by wav.pub's own listener API (UUID). Home payloads carry
    /// it as `id`; RSS payloads carry the same UUID in `wavpub:guid`.
    var syncID: String? {
        if Self.isUUID(id) { return id }
        if let wavpubGUID, Self.isUUID(wavpubGUID) { return wavpubGUID }
        if let rssGUID, Self.isUUID(rssGUID) { return rssGUID }
        return nil
    }

    /// Canonical WavPub WebVTT URL derived from `podcast:guid` + episode UUID.
    /// Works even when the original show RSS is blocked or omits
    /// `podcast:transcript`.
    var officialTranscriptURL: String? {
        guard let episodeUUID = syncID else { return nil }
        let rawPodcast = podcastGUID ?? showID
        guard Self.isUUID(rawPodcast) else { return nil }
        return "https://wav.pub/feed/\(rawPodcast)/transcripts/\(episodeUUID).vtt"
    }

    static func isUUID(_ value: String) -> Bool {
        UUID(uuidString: value) != nil
    }

    init(
        id: String,
        episodeID: String,
        title: String,
        showID: String,
        showTitle: String,
        showPath: String = "",
        path: String = "",
        dateText: String,
        dateFull: String = "",
        pubDate: String = "",
        durationSec: Int,
        durationText: String,
        cover: String?,
        initial: String = "播",
        tint: String = "a",
        audioURL: String,
        platformLabel: String = "",
        platformURL: String = "",
        why: String = "",
        categoryCode: String? = nil,
        categoryName: String? = nil,
        categoryPath: String? = nil,
        facts: [EpisodeFact] = [],
        palette: [String]? = nil,
        transcriptURL: String? = nil,
        transcriptType: String? = nil,
        transcriptLanguage: String? = nil,
        chaptersURL: String? = nil,
        feedURL: String? = nil,
        rssGUID: String? = nil,
        wavpubGUID: String? = nil,
        podcastGUID: String? = nil,
        notesHTML: String? = nil
    ) {
        self.id = id
        self.episodeID = episodeID
        self.title = title
        self.showID = showID
        self.showTitle = showTitle
        self.showPath = showPath
        self.path = path
        self.dateText = dateText
        self.dateFull = dateFull
        self.pubDate = pubDate
        self.durationSec = durationSec
        self.durationText = durationText
        self.cover = cover
        self.initial = initial
        self.tint = tint
        self.audioURL = audioURL
        self.platformLabel = platformLabel
        self.platformURL = platformURL
        self.why = why
        self.categoryCode = categoryCode
        self.categoryName = categoryName
        self.categoryPath = categoryPath
        self.facts = facts
        self.palette = palette
        self.transcriptURL = transcriptURL
        self.transcriptType = transcriptType
        self.transcriptLanguage = transcriptLanguage
        self.chaptersURL = chaptersURL
        self.feedURL = feedURL
        self.rssGUID = rssGUID
        self.wavpubGUID = wavpubGUID
        self.podcastGUID = podcastGUID
        self.notesHTML = notesHTML
    }

    func withFeed(_ url: String) -> Episode {
        var copy = self
        copy.feedURL = url
        return copy
    }

    var pageURL: URL? {
        path.isEmpty ? nil : URL(string: "https://wav.pub\(path)")
    }
}

// MARK: - Episode detail (full wav.pub episode page)

struct NoteBlock: Codable, Hashable, Identifiable {
    var id: String { "\(kind)-\(level ?? 0)-\(text.prefix(24))-\(text.count)" }
    let kind: String
    let text: String
    let level: Int?
}

struct EpisodeHighlight: Codable, Hashable, Identifiable {
    var id: String { "\(key)-\(label)-\(text.prefix(12))" }
    let key: String
    let label: String
    let text: String
}

struct EpisodeChapter: Codable, Hashable, Identifiable {
    var id: String { "\(at)-\(title)" }
    let at: Double
    let end: Double
    let atText: String
    let title: String
    let summary: String
}

struct EpisodeMention: Codable, Hashable, Identifiable {
    var id: String { "\(at)-\(name)" }
    let at: Double
    let atText: String
    let name: String
    let note: String
    let sentiment: String
    let word: String
    let brandURL: String
}

struct EpisodeAudience: Codable, Hashable {
    let line: String
    let who: String
}

struct EpisodeSchool: Codable, Hashable {
    let label: String
    let note: String
    let pct: Int?
}

struct EpisodePodcastInfo: Codable, Hashable {
    let pubID: String
    let title: String
    let url: String
    let cover: String?
    let blurb: String
    let episodes: Int
    let latestText: String
    let rss: String?
}

struct EpisodeDetailPayload: Codable {
    let generatedAt: String?
    let episode: Episode
    let feedURL: String?
    let rssURL: String?
    let description: String?
    let summary: String?
    let highlights: [EpisodeHighlight]
    let chapters: [EpisodeChapter]
    let mentions: [EpisodeMention]
    let audience: EpisodeAudience?
    let school: EpisodeSchool?
    let notes: [NoteBlock]
    let more: [Episode]
    let podcast: EpisodePodcastInfo?
}

// MARK: - WavPub built-in search

struct SearchTopPodcast: Codable, Hashable, Identifiable {
    var id: String { url.isEmpty ? title : url }
    let title: String
    let initial: String
    let tint: String
    let url: String
}

struct SearchBrand: Codable, Hashable {
    let id: String
    let name: String
    let mentions: Int
    let ads: Int
    let podcasts: Int
    let pos: Int
    let neu: Int
    let neg: Int
    let top: [SearchTopPodcast]
    let lastText: String
    let lastNote: String
    let url: String
}

struct SearchFacet: Codable, Hashable, Identifiable {
    var id: String { code }
    let code: String
    let name: String
    let count: Int
}

struct SearchPodcast: Codable, Hashable, Identifiable {
    var id: String { pubID.isEmpty ? title : pubID }
    let pubID: String
    let title: String
    let url: String
    let cover: String?
    let initial: String
    let tint: String
    let line: String
    let episodes: Int
}

struct SearchPayload: Codable {
    let q: String
    let query: String
    let degraded: Bool
    let brand: SearchBrand?
    let facets: [SearchFacet]
    let podcasts: [SearchPodcast]
    let episodes: [Episode]
    let rephrase: [String]
    let stale: Bool?
    let localFallback: Bool?
    let retryAfter: Int?
    let notice: String?
    let fetchedAt: String?
}

// MARK: - Category listing (public wav.pub category API)

struct CategoryRef: Codable, Hashable {
    let code: String
    let name: String
    let url: String
}

struct CategorySub: Codable, Hashable, Identifiable {
    var id: String { code }
    let code: String
    let name: String
    let count: Int
    let url: String
}

struct CategoryPagePayload: Codable {
    let fetchedAt: String?
    let cat1: CategoryRef
    let cat2: CategoryRef?
    let subs: [CategorySub]
    let darkHorses: [Episode]
    let darkWindow: Int
    let episodes: [Episode]
    let page: Int
    let hasMore: Bool
    let total: Int
    let description: String
}

// MARK: - Native podcast & brand pages (public wav.pub pages)

struct PodcastPageCategory: Codable, Hashable {
    let l1: String
    let l2: String
    let url: String
}

struct PodcastPageAI: Codable, Hashable {
    let positioning: String
    let audience: String
    let who: String
    let style: String
    let focus: String
}

struct PodcastPageMention: Codable, Hashable, Identifiable {
    var id: String { "\(name)-\(url)" }
    let name: String
    let count: Int
    let last: String
    let url: String
}

struct PodcastPagePlatform: Codable, Hashable {
    let label: String
    let url: String
}

struct PodcastPageInfo: Codable {
    let pubID: String
    let title: String
    let url: String
    let cover: String?
    let tint: String
    let initial: String
    let blurb: String
    let intro: String
    let introFull: String
    let author: String
    let sinceText: String
    let episodesCount: Int
    let latestText: String
    let feedURL: String?
    let categories: [PodcastPageCategory]
    let ai: PodcastPageAI
    let school: EpisodeSchool?
    let fitCats: [String]
    let mentions: [PodcastPageMention]
    let platforms: [PodcastPagePlatform]
}

struct PodcastPagePayload: Codable {
    let fetchedAt: String?
    let requestedId: String?
    let show: PodcastPageInfo
    let episodes: [Episode]
    let page: Int
    let pages: Int
    let order: String
}

struct BrandPageTabs: Codable, Hashable {
    let ad: Int
    let all: Int
    let mention: Int
}

struct BrandTopPod: Codable, Hashable, Identifiable {
    var id: String { path.isEmpty ? title : path }
    let title: String
    let url: String
    let cover: String?
    let initial: String
    let tint: String
    let path: String
    let countText: String

    /// wav.pub show id, e.g. "/p/bianjiaoliao" → "bianjiaoliao".
    var showID: String? {
        for candidate in [path, url] {
            if let range = candidate.range(of: "/p/") {
                let value = String(candidate[range.upperBound...]).split(separator: "/").first.map(String.init) ?? ""
                if !value.isEmpty { return value }
            }
        }
        return nil
    }
}

struct BrandCo: Codable, Hashable, Identifiable {
    var id: String { "\(name)-\(url)" }
    let name: String
    let count: Int
    let url: String

    var brandID: String? {
        if let range = url.range(of: "/brands/") {
            let value = String(url[range.upperBound...]).split(separator: "/").first.map(String.init) ?? ""
            return value.isEmpty ? nil : value
        }
        return nil
    }
}

struct BrandPageMoment: Codable, Hashable, Identifiable {
    var id: String { "\(at)-\(episode?.id ?? "")-\(text.prefix(12))" }
    let kind: String
    let text: String
    let tag: String
    let tagKind: String
    let at: Double
    let atText: String
    let week: String
    let episode: Episode?
}

struct BrandPageInfo: Codable {
    let id: String
    let name: String
    let mentions: Int
    let ads: Int
    let podcasts: Int
    let pos: Int
    let neu: Int
    let neg: Int
    let top: [SearchTopPodcast]
    let lastText: String
    let url: String
}

struct BrandPagePayload: Codable {
    let fetchedAt: String?
    let requestedId: String?
    let brand: BrandPageInfo
    let window: Int
    let intro: String
    let description: String
    let tabs: BrandPageTabs
    let weekly: [Int]
    let weekFrom: String
    let more: Int
    let page: Int
    let topPods: [BrandTopPod]
    let co: [BrandCo]
    let moments: [BrandPageMoment]
}

struct BrandRef: Identifiable, Hashable {
    let id: String
    let name: String
}

struct PodcastRef: Identifiable, Hashable {
    let id: String
    let title: String?
}

// MARK: - RSS models

struct PodcastShow: Codable, Identifiable, Hashable {
    var id: String { feedURL }
    let feedURL: String
    var title: String
    var author: String
    var summary: String
    var cover: String?
    var link: String?
    var episodes: [Episode]

    var displayInitial: String {
        String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1))
    }
}

// MARK: - Transcript models

enum TranscriptSource: String, Codable {
    case vtt
    case local
    case demo
}

enum TranscriptStatus: String, Codable {
    case none
    case loading
    case ready
    case needsLocal
    case transcribing
    case failed
}

struct TranscriptLine: Codable, Hashable, Identifiable {
    var id: String { "\(start)-\(end)-\(text.prefix(8))" }
    let start: Double
    let end: Double
    let text: String
    var isFinal: Bool = true
}

struct TranscriptDocument: Codable {
    var episodeID: String
    var source: TranscriptSource
    var lines: [TranscriptLine]
    var updatedAt: Date
    var coveredUntil: Double
    var isComplete: Bool
}

// MARK: - Download model

enum DownloadPhase: String, Codable {
    case notDownloaded
    case downloading
    case paused
    case completed
    case failed
}

struct DownloadRecord: Codable, Identifiable, Hashable {
    var id: String { episodeID }
    let episodeID: String
    var title: String
    var showTitle: String
    var cover: String?
    var fileName: String
    var totalBytes: Int64
    var createdAt: Date
    var durationSec: Int
}

struct ActiveDownload: Equatable {
    var progress: Double
    var receivedBytes: Int64
    var totalBytes: Int64
    var phase: DownloadPhase
    var error: String?
}

// MARK: - Formatting helpers

enum TimeFormat {
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    static func chineseDuration(_ seconds: Int) -> String {
        if seconds <= 0 { return "未知时长" }
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        if h > 0 { return "\(h) 小时 \(m) 分" }
        return "\(max(1, m)) 分钟"
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    func strippingHTML() -> String {
        guard contains("<") else { return self }
        var result = self
            .replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "</p>", with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&mdash;", "—"),
            ("&ndash;", "–"), ("&hellip;", "…"), ("&ldquo;", "“"), ("&rdquo;", "”"),
            ("&lsquo;", "‘"), ("&rsquo;", "’"),
        ]
        for (entity, value) in entities { result = result.replacingOccurrences(of: entity, with: value) }
        result = result.replacingOccurrences(of: "&#(\\d+);", with: "", options: .regularExpression)
        return result
            .replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
