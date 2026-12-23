import Foundation

enum WavPubCatalogError: LocalizedError {
    case invalidURL
    case invalidPayload(String)
    case http(Int, String)
    case rateLimited(retryAfter: Int?, message: String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "请求地址无效"
        case .invalidPayload(let message):
            return message
        case .http(let code, let message):
            return message.isEmpty ? "声湃返回 HTTP \(code)" : message
        case .rateLimited(_, let message):
            return message
        case .network(let message):
            return message
        }
    }
}

/// Decodes public wav.pub pages and APIs directly on-device and maps them into
/// the SwiftUI model types.
enum WavPubCatalogMapper {
    // MARK: JSON helpers

    private static func dict(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    private static func array(_ value: Any?) -> [Any] {
        value as? [Any] ?? []
    }

    private static func optText(_ value: Any?) -> String? {
        guard let value, !(value is NSNull) else { return nil }
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func text(_ value: Any?, _ fallback: String = "") -> String {
        optText(value) ?? fallback
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        return value.isEmpty ? nil : value
    }

    private static func optInt(_ value: Any?) -> Int? {
        guard let value, !(value is NSNull) else { return nil }
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(Double(text) ?? 0) }
        return nil
    }

    private static func int(_ value: Any?, _ fallback: Int = 0) -> Int {
        optInt(value) ?? fallback
    }

    private static func optDouble(_ value: Any?) -> Double? {
        guard let value, !(value is NSNull) else { return nil }
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text) }
        return nil
    }

    private static func double(_ value: Any?, _ fallback: Double = 0) -> Double {
        optDouble(value) ?? fallback
    }

    private static func bool(_ value: Any?, _ fallback: Bool = false) -> Bool {
        guard let value, !(value is NSNull) else { return fallback }
        if let number = value as? NSNumber { return number.boolValue }
        if let text = value as? String {
            let lowered = text.lowercased()
            return lowered == "true" || lowered == "1"
        }
        return fallback
    }

    private static func isoNow() -> String {
        ISO8601DateFormatter().string(from: Date())
    }

    // MARK: Nuxt devalue decoder

    static func decodeNuxtRoot(html: String) throws -> [String: Any] {
        guard let regex = try? NSRegularExpression(
            pattern: #"<script[^>]*id="__NUXT_DATA__"[^>]*>([\s\S]*?)</script>"#,
            options: [.caseInsensitive]
        ) else {
            throw WavPubCatalogError.invalidPayload("Nuxt payload not found")
        }
        let ns = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2 else {
            throw WavPubCatalogError.invalidPayload("Nuxt payload not found")
        }
        let payloadText = ns.substring(with: match.range(at: 1))
        guard let data = payloadText.data(using: .utf8),
              let flat = try JSONSerialization.jsonObject(with: data) as? [Any] else {
            throw WavPubCatalogError.invalidPayload("Nuxt payload is invalid")
        }

        var seen = Set<Int>()

        func ref(_ index: Int) -> Any {
            if index == -1 { return NSNull() }
            if index == -2 { return NSNumber(value: Double.nan) }
            if index == -3 { return NSNumber(value: Double.infinity) }
            if index == -4 { return NSNumber(value: -Double.infinity) }
            if index == -5 { return NSNumber(value: -0.0) }
            guard index >= 0, index < flat.count else { return NSNull() }
            let value = flat[index]
            if let number = value as? NSNumber {
                if CFGetTypeID(number) == CFBooleanGetTypeID() {
                    return number.boolValue
                }
                return number
            }
            if value is String || value is NSNull {
                return value
            }
            if seen.contains(index) { return NSNull() }
            seen.insert(index)
            let decoded = decode(value)
            seen.remove(index)
            return decoded
        }

        func decode(_ value: Any) -> Any {
            if let number = value as? NSNumber {
                if CFGetTypeID(number) == CFBooleanGetTypeID() {
                    return number.boolValue
                }
                return ref(number.intValue)
            }
            if value is String || value is NSNull {
                return value
            }
            if let list = value as? [Any] {
                if let marker = list.first as? String {
                    switch marker {
                    case "ShallowReactive", "Reactive", "Ref", "ShallowRef":
                        if list.count > 1, let number = list[1] as? NSNumber,
                           CFGetTypeID(number) != CFBooleanGetTypeID() {
                            return ref(number.intValue)
                        }
                        return NSNull()
                    case "Set", "EmptyRef":
                        return [Any]()
                    case "Map":
                        return [String: Any]()
                    case "NuxtError":
                        return ["error": true]
                    case "Date", "BigInt", "RegExp":
                        return list.count > 1 ? list[1] : NSNull()
                    default:
                        break
                    }
                }
                return list.map { decode($0) }
            }
            if let object = value as? [String: Any] {
                var output: [String: Any] = [:]
                for (key, item) in object {
                    output[key] = decode(item)
                }
                return output
            }
            return value
        }

        guard let root = ref(0) as? [String: Any] else {
            throw WavPubCatalogError.invalidPayload("Nuxt root is invalid")
        }
        return dict(root["data"]) ?? [:]
    }

    // MARK: Episode / home

    static func mapFact(_ value: Any?) -> EpisodeFact? {
        guard let item = dict(value) else { return nil }
        let combined = "\(text(item["pre"]))\(text(item["b"]))\(text(item["post"]))"
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !combined.isEmpty else { return nil }
        return EpisodeFact(kind: text(item["kind"], "other"), text: combined)
    }

    static func mapEpisode(_ value: Any?) -> Episode? {
        guard let e = dict(value) else { return nil }
        let podcast = dict(e["podcast"]) ?? [:]
        let player = dict(e["player"]) ?? [:]
        let platform = dict(e["platform"]) ?? [:]
        let category = dict(e["cat"])
        let facts = array(e["facts"]).compactMap(mapFact)
        let paletteValues = array(e["palette"]).compactMap(optText)
        let palette = paletteValues.count >= 3 ? Array(paletteValues.prefix(3)) : nil
        let duration = optInt(e["duration_sec"]) ?? optInt(player["duration_sec"]) ?? 0
        let cover = nonEmpty(optText(e["cover"]))
        return Episode(
            id: text(e["id"]),
            episodeID: text(e["download_id"]),
            title: text(e["title"], "未命名单集"),
            showID: text(podcast["pub_id"]),
            showTitle: text(podcast["title"], "未知节目"),
            showPath: text(podcast["url"]),
            path: text(e["url"]),
            dateText: text(e["date_text"]),
            dateFull: text(e["date_full"], text(e["pub_date"])),
            pubDate: text(e["pub_date"]),
            durationSec: duration,
            durationText: text(e["dur_text"]),
            cover: cover,
            initial: text(e["initial"], "播"),
            tint: text(e["tint"], "a"),
            audioURL: text(player["src"]),
            platformLabel: text(platform["label"]),
            platformURL: text(platform["url"]),
            why: text(e["why"]),
            categoryCode: category.map { text($0["code"]) },
            categoryName: category == nil ? nil : text(category?["name"]),
            categoryPath: category == nil ? nil : text(category?["url"]),
            facts: facts,
            palette: palette
        )
    }

    static func mapHomePayload(_ raw: [String: Any]) throws -> HomePayload {
        let home = dict(raw["home-v2"]) ?? raw
        guard let hero = mapEpisode(home["hero"]) else {
            throw WavPubCatalogError.invalidPayload("Unexpected home payload")
        }

        let categories = array(home["categories"]).compactMap { value -> PodcastCategory? in
            guard let c = dict(value) else { return nil }
            return PodcastCategory(
                code: text(c["code"]),
                name: text(c["name"]),
                count: int(c["count"]),
                url: text(c["url"])
            )
        }
        let brands = array(home["radar"]).compactMap { value -> Brand? in
            guard let b = dict(value) else { return nil }
            return Brand(
                id: text(b["id"]),
                name: text(b["name"]),
                episodes: int(b["episodes"]),
                mentions: int(b["mentions"]),
                ads: int(b["ads"]),
                url: text(b["url"])
            )
        }
        let radarFirst: BrandDetail? = dict(home["radar_first"]).map { first in
            let moments = array(first["moments"]).compactMap { value -> BrandMoment? in
                guard let m = dict(value), let episode = mapEpisode(m["episode"]) else { return nil }
                return BrandMoment(
                    kind: text(m["kind"], "mention"),
                    text: text(m["text"]),
                    tag: text(m["tag"]),
                    atText: text(m["at_text"]),
                    episode: episode
                )
            }
            return BrandDetail(
                id: text(first["id"]),
                name: text(first["name"]),
                url: text(first["url"]),
                sub: text(first["sub"]),
                moments: moments
            )
        }
        let searchChips = array(dict(home["search"])?["home"]).compactMap { item -> String? in
            let value = optText(dict(item)?["text"]) ?? ""
            return value.isEmpty ? nil : value
        }
        let greeting = text(dict(home["batch"])?["greeting"], "你好")
        let batchLabel = text(dict(home["batch"])?["label"], "今天这一批")
        let siteGeneratedAt = text(dict(home["site"])?["generated_at"])

        return HomePayload(
            generatedAt: isoNow(),
            siteGeneratedAt: siteGeneratedAt,
            greeting: greeting,
            batchLabel: batchLabel,
            searchChips: searchChips,
            hero: hero,
            discover: array(home["discover"]).compactMap(mapEpisode),
            categories: categories,
            brands: brands,
            radarFirst: radarFirst,
            adv: array(home["adv"]).compactMap(mapEpisode),
            latest: array(home["latest"]).compactMap(mapEpisode),
            how: defaultHow,
            claim: defaultClaim
        )
    }

    private static let defaultHow = HowSection(
        intro: "声湃不是播客平台，是播客的发现与分发工具：节目在哪个平台就还在哪个平台听，我们负责把藏得深的好节目找出来，让它们被更多听众、广告主和平台看见。",
        steps: [
            HowStep(number: "01", title: "听得清", body: "先量音质：响度、底噪、截断、口齿清晰度。录得糟的节目很难被听完，这是第一道。"),
            HowStep(number: "02", title: "听得懂", body: "整集转写，AI 读懂它在讲什么：主题、章节、受众是谁、信息是不是一手的、论证站不站得住，再归到 21 个分类里。"),
            HowStep(number: "03", title: "听得出", body: "用同一把尺子衡量每一期，尺子来自一组人工精读过的基准播客。我们挑的是值得你花一小时的那一期，不是最响的那一期。"),
        ]
    )

    private static let defaultClaim = ClaimBand(
        title: "你是播客主？把节目带到声湃",
        body: "同步你在小宇宙、喜马拉雅的 RSS，或者直接在声湃发布。声湃读懂你的每一期，把节目画像推荐给正在找播客合作的广告主，帮你拿到更多广告投放机会。",
        url: "https://wav.pub/claim"
    )

    // MARK: Episode detail

    static func pickEpisodePage(_ root: [String: Any]) throws -> [String: Any] {
        for (key, value) in root where key.hasPrefix("ep:") {
            if let page = dict(value) { return page }
        }
        if root["episode"] != nil { return root }
        throw WavPubCatalogError.invalidPayload("Episode data not found in page payload")
    }

    static func mapEpisodeDetail(_ page: [String: Any], transcriptURL: String?) throws -> EpisodeDetailPayload {
        guard let raw = dict(page["episode"]), var episode = mapEpisode(raw) else {
            throw WavPubCatalogError.invalidPayload("Unexpected episode page payload")
        }
        let whereRaw = dict(page["where"])
        let wherePlatform = dict(whereRaw?["platform"])
        if episode.platformLabel.isEmpty {
            episode.platformLabel = text(wherePlatform?["label"])
        }
        if episode.platformURL.isEmpty {
            episode.platformURL = text(wherePlatform?["url"])
        }
        if let transcriptURL, !transcriptURL.isEmpty {
            episode.transcriptURL = transcriptURL
            episode.transcriptType = "text/vtt"
            episode.transcriptLanguage = "zh-CN"
        }

        let podcastRaw = dict(page["podcast"]) ?? [:]
        let rawPodcast = dict(raw["podcast"])
        let feedURL = nonEmpty(text(podcastRaw["rss"]))
            ?? nonEmpty(text(whereRaw?["rss"]))
            ?? nonEmpty(text(raw["feed"]))

        let highlights = array(page["highlights"]).compactMap { value -> EpisodeHighlight? in
            guard let h = dict(value) else { return nil }
            let body = text(h["text"])
            guard !body.isEmpty else { return nil }
            return EpisodeHighlight(key: text(h["key"]), label: text(h["label"]), text: body)
        }
        let chapters = array(page["chapters"]).compactMap { value -> EpisodeChapter? in
            guard let c = dict(value) else { return nil }
            return EpisodeChapter(
                at: double(c["at"]),
                end: double(c["end"]),
                atText: text(c["at_text"], text(c["atText"])),
                title: text(c["title"]),
                summary: text(c["summary"])
            )
        }
        let mentions = array(page["mentions"]).compactMap { value -> EpisodeMention? in
            guard let m = dict(value) else { return nil }
            return EpisodeMention(
                at: double(m["at"]),
                atText: text(m["at_text"], text(m["atText"])),
                name: text(m["name"]),
                note: text(m["note"]),
                sentiment: text(m["sentiment"]),
                word: text(m["word"]),
                brandURL: text(m["brand_url"])
            )
        }
        let audience = dict(page["audience"]).map {
            EpisodeAudience(line: text($0["line"]), who: text($0["who"]))
        }
        let school = dict(page["school"]).map {
            EpisodeSchool(label: text($0["label"]), note: text($0["note"]), pct: optInt($0["pct"]))
        }
        let notes = HTMLNoteParser.blocks(from: text(page["notes_html"]))
        let more = array(page["more"]).compactMap(mapEpisode)
        let podcast = EpisodePodcastInfo(
            pubID: text(podcastRaw["pub_id"], text(rawPodcast?["pub_id"])),
            title: text(podcastRaw["title"], text(rawPodcast?["title"])),
            url: text(podcastRaw["url"], text(rawPodcast?["url"])),
            cover: nonEmpty(optText(podcastRaw["cover"])),
            blurb: text(podcastRaw["blurb"]),
            episodes: int(podcastRaw["episodes"]),
            latestText: text(podcastRaw["latest_text"]),
            rss: feedURL
        )

        return EpisodeDetailPayload(
            generatedAt: isoNow(),
            episode: episode,
            feedURL: feedURL,
            rssURL: feedURL,
            description: text(page["description"]),
            summary: text(page["summary"]),
            highlights: highlights,
            chapters: chapters,
            mentions: mentions,
            audience: audience,
            school: school,
            notes: notes,
            more: more,
            podcast: podcast
        )
    }

    // MARK: Search

    static func mapSearchPayload(_ raw: Any, query: String) throws -> SearchPayload {
        guard let r = dict(raw) else {
            throw WavPubCatalogError.invalidPayload("Unexpected search payload")
        }
        let brandRaw = dict(r["brand"])
        let brand: SearchBrand? = brandRaw.map { b in
            let top = array(b["top"]).compactMap { value -> SearchTopPodcast? in
                guard let item = dict(value) else { return nil }
                return SearchTopPodcast(
                    title: text(item["title"]),
                    initial: text(item["initial"]),
                    tint: text(item["tint"], "a"),
                    url: text(item["url"])
                )
            }
            return SearchBrand(
                id: text(b["id"]),
                name: text(b["name"]),
                mentions: int(b["mentions"]),
                ads: int(b["ads"]),
                podcasts: int(b["podcasts"]),
                pos: int(b["pos"]),
                neu: int(b["neu"]),
                neg: int(b["neg"]),
                top: top,
                lastText: text(b["last_text"]),
                lastNote: text(b["last_note"]),
                url: text(b["url"])
            )
        }
        let facets = array(r["facets"]).compactMap { value -> SearchFacet? in
            guard let f = dict(value) else { return nil }
            return SearchFacet(
                code: text(f["code"]),
                name: text(f["name"]),
                count: optInt(f["n"]) ?? optInt(f["count"]) ?? 0
            )
        }
        let podcasts = array(r["podcasts"]).compactMap { value -> SearchPodcast? in
            guard let p = dict(value) else { return nil }
            return SearchPodcast(
                pubID: text(p["pub_id"]),
                title: text(p["title"], "未命名节目"),
                url: text(p["url"]),
                cover: nonEmpty(optText(p["cover"])),
                initial: text(p["initial"], "播"),
                tint: text(p["tint"], "a"),
                line: text(p["line"]),
                episodes: int(p["episodes"])
            )
        }
        let rephrase = array(r["rephrase"]).compactMap { value -> String? in
            let text = optText(value) ?? ""
            return text.isEmpty ? nil : text
        }
        return SearchPayload(
            q: text(r["q"], query),
            query: query,
            degraded: bool(r["degraded"]),
            brand: brand,
            facets: facets,
            podcasts: podcasts,
            episodes: array(r["episodes"]).compactMap(mapEpisode),
            rephrase: rephrase,
            stale: nil,
            localFallback: nil,
            retryAfter: nil,
            notice: nil,
            fetchedAt: nil
        )
    }

    // MARK: Show / brand / category

    private static func pickShowPage(_ root: [String: Any]) -> [String: Any]? {
        if dict(root["podcast"]) != nil, root["episodes"] is [Any] { return root }
        for value in root.values {
            guard let item = dict(value), dict(item["podcast"]) != nil, item["episodes"] is [Any] else { continue }
            return item
        }
        return nil
    }

    static func mapShowPage(_ root: [String: Any], requestedId: String) throws -> PodcastPagePayload {
        guard let raw = pickShowPage(root), let p = dict(raw["podcast"]) else {
            throw WavPubCatalogError.invalidPayload("Unexpected show page payload")
        }
        let whereRaw = dict(p["where"])
        let feedURL = nonEmpty(text(p["rss"])) ?? nonEmpty(text(whereRaw?["rss"]))
        var platformRaw = array(whereRaw?["platforms"])
        if platformRaw.isEmpty, let single = dict(whereRaw?["platform"]) {
            platformRaw = [single]
        }
        let episodes = array(raw["episodes"]).compactMap(mapEpisode)
        let aiRaw = dict(p["ai"]) ?? [:]
        let categories = array(p["cats"]).compactMap { value -> PodcastPageCategory? in
            guard let c = dict(value) else { return nil }
            return PodcastPageCategory(l1: text(c["l1"]), l2: text(c["l2"]), url: text(c["url"]))
        }
        let mentions = array(p["mentions"]).compactMap { value -> PodcastPageMention? in
            guard let m = dict(value) else { return nil }
            return PodcastPageMention(name: text(m["name"]), count: int(m["n"]), last: text(m["last"]), url: text(m["url"]))
        }
        let platforms = platformRaw.compactMap { value -> PodcastPagePlatform? in
            guard let pl = dict(value) else { return nil }
            return PodcastPagePlatform(label: text(pl["label"]), url: text(pl["url"]))
        }
        let school = dict(p["school"]).map {
            EpisodeSchool(label: text($0["label"]), note: text($0["note"]), pct: optInt($0["pct"]))
        }
        let show = PodcastPageInfo(
            pubID: text(p["pub_id"], requestedId),
            title: text(p["title"], "未命名节目"),
            url: text(p["url"], "/p/\(requestedId)"),
            cover: nonEmpty(optText(p["cover"])),
            tint: text(p["tint"], "a"),
            initial: text(p["initial"], "播"),
            blurb: text(p["blurb"]),
            intro: text(p["intro"]),
            introFull: text(p["intro_full"], text(p["description"])),
            author: text(p["author"]),
            sinceText: text(p["since_text"]),
            episodesCount: int(p["episodes"], episodes.count),
            latestText: text(p["latest_text"]),
            feedURL: feedURL,
            categories: categories,
            ai: PodcastPageAI(
                positioning: text(aiRaw["positioning"]),
                audience: text(aiRaw["audience"]),
                who: text(aiRaw["who"]),
                style: text(aiRaw["style"]),
                focus: text(aiRaw["focus"])
            ),
            school: school,
            fitCats: array(p["fit_cats"]).compactMap(optText),
            mentions: mentions,
            platforms: platforms
        )
        return PodcastPagePayload(
            fetchedAt: isoNow(),
            requestedId: requestedId,
            show: show,
            episodes: episodes,
            page: int(raw["page"], 1),
            pages: int(raw["pages"], 1),
            order: text(raw["order"], "new")
        )
    }

    private static func pickBrandPage(_ root: [String: Any]) -> [String: Any]? {
        if dict(root["brand"]) != nil, root["moments"] is [Any] { return root }
        for value in root.values {
            guard let item = dict(value), dict(item["brand"]) != nil, item["moments"] is [Any] else { continue }
            return item
        }
        return nil
    }

    static func mapBrandPage(_ root: [String: Any], requestedId: String) throws -> BrandPagePayload {
        guard let raw = pickBrandPage(root), let b = dict(raw["brand"]) else {
            throw WavPubCatalogError.invalidPayload("Unexpected brand page payload")
        }
        let top = array(b["top"]).compactMap { value -> SearchTopPodcast? in
            guard let t = dict(value) else { return nil }
            return SearchTopPodcast(
                title: text(t["title"]),
                initial: text(t["initial"]),
                tint: text(t["tint"], "a"),
                url: text(t["url"])
            )
        }
        let topPods = array(raw["top_pods"]).compactMap { value -> BrandTopPod? in
            guard let tp = dict(value) else { return nil }
            return BrandTopPod(
                title: text(tp["title"]),
                url: text(tp["url"]),
                cover: nonEmpty(optText(tp["cover"])),
                initial: text(tp["initial"]),
                tint: text(tp["tint"], "a"),
                path: text(tp["path"]),
                countText: text(tp["n_text"])
            )
        }
        let co = array(raw["co"]).compactMap { value -> BrandCo? in
            guard let item = dict(value) else { return nil }
            return BrandCo(name: text(item["name"]), count: int(item["n"]), url: text(item["url"]))
        }
        let moments = array(raw["moments"]).compactMap { value -> BrandPageMoment? in
            guard let m = dict(value), let episode = mapEpisode(m["episode"]) else { return nil }
            return BrandPageMoment(
                kind: text(m["kind"], "mention"),
                text: text(m["text"]),
                tag: text(m["tag"]),
                tagKind: text(m["tag_kind"], text(m["tagKind"])),
                at: double(m["at"]),
                atText: text(m["at_text"], text(m["atText"])),
                week: m["week"] == nil || m["week"] is NSNull ? "" : text(m["week"]),
                episode: episode
            )
        }
        let weekly = array(raw["weekly"]).map { optInt($0) ?? 0 }
        let tabsRaw = dict(raw["tabs"]) ?? [:]
        return BrandPagePayload(
            fetchedAt: isoNow(),
            requestedId: requestedId,
            brand: BrandPageInfo(
                id: text(b["id"], requestedId),
                name: text(b["name"]),
                mentions: int(b["mentions"]),
                ads: int(b["ads"]),
                podcasts: int(b["podcasts"]),
                pos: int(b["pos"]),
                neu: int(b["neu"]),
                neg: int(b["neg"]),
                top: top,
                lastText: text(b["last_text"]),
                url: text(b["url"], "/brands/\(requestedId)")
            ),
            window: int(raw["window"], 90),
            intro: text(raw["intro"]),
            description: text(raw["description"]),
            tabs: BrandPageTabs(
                ad: int(tabsRaw["ad"]),
                all: int(tabsRaw["all"]),
                mention: int(tabsRaw["mention"])
            ),
            weekly: weekly,
            weekFrom: text(raw["week_from"]),
            more: int(raw["more"]),
            page: int(raw["page"], 1),
            topPods: topPods,
            co: co,
            moments: moments
        )
    }

    static func mapCategoryPayload(_ raw: [String: Any], cat1: String, cat2: String, page: Int) -> CategoryPagePayload {
        func categoryRef(_ value: Any?) -> CategoryRef? {
            guard let c = dict(value) else { return nil }
            return CategoryRef(code: text(c["code"]), name: text(c["name"]), url: text(c["url"]))
        }
        let subs = array(raw["subs"]).compactMap { value -> CategorySub? in
            guard let s = dict(value) else { return nil }
            return CategorySub(code: text(s["code"]), name: text(s["name"]), count: int(s["count"]), url: text(s["url"]))
        }
        return CategoryPagePayload(
            fetchedAt: isoNow(),
            cat1: categoryRef(raw["cat1"]) ?? CategoryRef(code: cat1, name: cat1, url: "/c/\(cat1)"),
            cat2: categoryRef(raw["cat2"]),
            subs: subs,
            darkHorses: array(raw["dark_horses"]).compactMap(mapEpisode),
            darkWindow: int(raw["dark_window"]),
            episodes: array(raw["episodes"]).compactMap(mapEpisode),
            page: int(raw["page"], page),
            hasMore: bool(raw["has_more"]),
            total: int(raw["total"]),
            description: text(raw["description"])
        )
    }
}
