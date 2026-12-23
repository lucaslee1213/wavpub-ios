import Foundation

// MARK: - RSS parser (RSS 2.0 + iTunes + Podcasting 2.0 transcript/chapters)

final class RSSParserDelegate: NSObject, XMLParserDelegate {
    private var insideItem = false
    private var insideChannel = false
    private var currentElement = ""
    private var textBuffer = ""

    // Channel
    private var channelTitle = ""
    private var channelAuthor = ""
    private var channelDescription = ""
    private var channelLink = ""
    private var channelImage: String?
    private var channelImageHref: String?
    private var channelPodcastGUID = ""

    // Item
    private var itemTitle = ""
    private var itemGUID = ""
    private var itemPubDate = ""
    private var itemDuration = ""
    private var itemDescription = ""
    private var itemContent = ""
    private var itemLink = ""
    private var itemImage: String?
    private var itemAudioURL = ""
    private var itemAudioType = ""
    private var itemTranscriptURL: String?
    private var itemTranscriptType: String?
    private var itemTranscriptLanguage: String?
    private var itemChaptersURL: String?
    private var items: [RawFeedItem] = []

    struct RawFeedItem {
        var title = ""
        var guid = ""
        var pubDate = ""
        var duration = ""
        var description = ""
        var content = ""
        var link = ""
        var image: String?
        var audioURL = ""
        var audioType = ""
        var transcriptURL: String?
        var transcriptType: String?
        var transcriptLanguage: String?
        var chaptersURL: String?
        var wavpubGUID = ""
    }

    func parse(data: Data) -> PodcastShow? {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else { return nil }

        let feedTitle = channelTitle.trimmed.isEmpty ? "未命名节目" : channelTitle.trimmed
        let cover = channelImage ?? channelImageHref ?? items.compactMap(\.image).first
        let author = channelAuthor.trimmed
        let summary = channelDescription.strippingHTML()

        let iso = ISO8601DateFormatter()
        let rfc = DateFormatter()
        rfc.locale = Locale(identifier: "en_US_POSIX")
        rfc.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        let shortDate = DateFormatter()
        shortDate.locale = Locale(identifier: "zh_CN")
        shortDate.dateFormat = "M月d日"
        let fullDate = DateFormatter()
        fullDate.locale = Locale(identifier: "zh_CN")
        fullDate.dateFormat = "yyyy 年 M 月 d 日"

        let episodes: [Episode] = items.compactMap { item in
            let audio = item.audioURL.trimmed
            guard !audio.isEmpty, URL(string: audio) != nil else { return nil }
            let guid = item.guid.trimmed.isEmpty ? audio : item.guid.trimmed
            let date = iso.date(from: item.pubDate) ?? rfc.date(from: item.pubDate)
            let seconds = Self.parseDuration(item.duration)
            let dateText = date.map { shortDate.string(from: $0) } ?? ""
            let dateFull = date.map { fullDate.string(from: $0) } ?? ""
            let notes = item.content.isEmpty ? item.description : item.content
            let summaryText = (item.description.isEmpty ? notes : item.description).strippingHTML()
            let image = item.image ?? cover
            let transcript = item.transcriptURL.flatMap { URL(string: $0) }?.absoluteString ?? ""
            let chapters = item.chaptersURL.flatMap { URL(string: $0) }?.absoluteString
            let wavpubGUID = item.wavpubGUID.trimmed
            let podcastGUID = channelPodcastGUID.trimmed
            return Episode(
                id: "rss-\(guid)",
                episodeID: "",
                title: item.title.trimmed.isEmpty ? "未命名单集" : item.title.trimmed,
                showID: feedTitle,
                showTitle: feedTitle,
                showPath: item.link,
                dateText: dateText.isEmpty ? "RSS 单集" : dateText,
                dateFull: dateFull,
                pubDate: item.pubDate,
                durationSec: seconds,
                durationText: TimeFormat.chineseDuration(seconds),
                cover: image,
                initial: String(feedTitle.prefix(1)),
                audioURL: audio,
                why: summaryText,
                transcriptURL: transcript,
                transcriptType: item.transcriptType,
                transcriptLanguage: item.transcriptLanguage,
                chaptersURL: chapters,
                rssGUID: guid,
                wavpubGUID: wavpubGUID.isEmpty ? nil : wavpubGUID,
                podcastGUID: podcastGUID.isEmpty ? nil : podcastGUID,
                notesHTML: notes
            )
        }

        let feedURL = currentFeedURL
        return PodcastShow(
            feedURL: feedURL,
            title: feedTitle,
            author: author,
            summary: summary,
            cover: cover,
            link: channelLink.trimmed.isEmpty ? nil : channelLink.trimmed,
            episodes: episodes
        )
    }

    var currentFeedURL = ""

    static func parseDuration(_ raw: String) -> Int {
        let value = raw.trimmed
        if value.isEmpty { return 0 }
        if value.contains(":") {
            let parts = value.split(separator: ":").compactMap { Double($0) }
            if parts.count == 3 { return Int(parts[0] * 3600 + parts[1] * 60 + parts[2]) }
            if parts.count == 2 { return Int(parts[0] * 60 + parts[1]) }
        }
        return Int(Double(value) ?? 0)
    }

    // MARK: XMLParserDelegate

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        currentElement = elementName
        textBuffer = ""
        switch elementName {
        case "channel":
            insideChannel = true
        case "item":
            insideItem = true
            items.append(RawFeedItem())
        case "enclosure":
            if insideItem, let url = attributeDict["url"], !url.isEmpty {
                items[items.count - 1].audioURL = url
                items[items.count - 1].audioType = attributeDict["type"] ?? ""
            }
        case "itunes:image":
            if let href = attributeDict["href"], !href.isEmpty {
                if insideItem { items[items.count - 1].image = href } else { channelImageHref = href }
            }
        case "podcast:transcript":
            if insideItem, let url = attributeDict["url"], !url.isEmpty {
                let type = attributeDict["type"] ?? "text/vtt"
                if items[items.count - 1].transcriptURL == nil || type == "text/vtt" {
                    items[items.count - 1].transcriptURL = url
                    items[items.count - 1].transcriptType = type
                    items[items.count - 1].transcriptLanguage = attributeDict["language"]
                }
            }
        case "podcast:chapters":
            if insideItem, let url = attributeDict["url"] {
                items[items.count - 1].chaptersURL = url
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let text = String(data: CDATABlock, encoding: .utf8) {
            textBuffer += text
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        let value = textBuffer
        textBuffer = ""
        if insideItem {
            switch elementName {
            case "title": items[items.count - 1].title += value
            case "guid": items[items.count - 1].guid += value
            case "pubDate": items[items.count - 1].pubDate += value
            case "itunes:duration": items[items.count - 1].duration += value
            case "description": items[items.count - 1].description += value
            case "content:encoded": items[items.count - 1].content += value
            case "link": items[items.count - 1].link += value
            case "wavpub:guid": items[items.count - 1].wavpubGUID += value
            case "url":
                if currentElement == "url", itemImage == nil {
                    // Handled below using the element stack is ambiguous; <itunes:image href>
                    // is preferred, and channel cover is used as fallback.
                }
            case "item":
                insideItem = false
            default:
                break
            }
        } else if insideChannel {
            switch elementName {
            case "title": if channelTitle.trimmed.isEmpty { channelTitle = value }
            case "itunes:author", "author": if channelAuthor.isEmpty { channelAuthor += value }
            case "description", "itunes:summary": if channelDescription.isEmpty { channelDescription += value }
            case "link": if channelLink.isEmpty { channelLink += value }
            case "url": if channelImage == nil { channelImage = value.trimmed }
            case "podcast:guid": channelPodcastGUID += value
            case "channel": insideChannel = false
            default: break
            }
        }
        currentElement = ""
    }
}

// MARK: - FeedStore

@MainActor
final class FeedStore: ObservableObject {
    @Published var shows: [PodcastShow] = []
    @Published var refreshingFeeds: Set<String> = []
    @Published var errors: [String: String] = [:]
    @Published var lastUpdated: Date?

    private var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 25
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    init() {}

    var allEpisodes: [Episode] {
        shows.flatMap(\.episodes)
    }

    func episodesWithTranscript() -> [Episode] {
        allEpisodes.filter { $0.hasRSSVTT }
    }

    func find(cacheKey: String) -> (show: PodcastShow, episode: Episode)? {
        for show in shows {
            if let episode = show.episodes.first(where: { $0.cacheKey == cacheKey }) {
                return (show, episode)
            }
        }
        return nil
    }

    @discardableResult
    func addFeed(urlString: String) async throws -> PodcastShow {
        let normalized = Self.normalizeFeedURL(urlString)
        guard let url = URL(string: normalized), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            throw FeedError.invalidURL
        }
        refreshingFeeds.insert(normalized)
        defer { refreshingFeeds.remove(normalized) }
        do {
            let show = try await fetchShow(url: url)
            if let index = shows.firstIndex(where: { $0.feedURL == normalized }) {
                shows[index] = show
            } else {
                shows.append(show)
            }
            errors[normalized] = nil
            lastUpdated = Date()
            return show
        } catch {
            errors[normalized] = Self.friendlyMessage(error)
            throw error
        }
    }

    func refreshAll() async {
        await withTaskGroup(of: Void.self) { group in
            for show in shows {
                group.addTask { [weak self] in
                    await self?.refresh(feedURL: show.feedURL)
                }
            }
        }
    }

    func refresh(feedURL: String) async {
        guard !refreshingFeeds.contains(feedURL), let url = URL(string: feedURL) else { return }
        refreshingFeeds.insert(feedURL)
        defer { refreshingFeeds.remove(feedURL) }
        do {
            let updated = try await fetchShow(url: url)
            if let index = shows.firstIndex(where: { $0.feedURL == feedURL }) {
                shows[index] = updated
            } else {
                shows.append(updated)
            }
            errors[feedURL] = nil
            lastUpdated = Date()
        } catch {
            errors[feedURL] = Self.friendlyMessage(error)
        }
    }

    func removeFeed(feedURL: String) {
        shows.removeAll { $0.feedURL == feedURL }
        errors[feedURL] = nil
    }

    func updatedEpisode(_ episode: Episode) {
        for sIndex in shows.indices {
            if let eIndex = shows[sIndex].episodes.firstIndex(where: { $0.cacheKey == episode.cacheKey }) {
                shows[sIndex].episodes[eIndex] = episode
                return
            }
        }
    }

    private func fetchShow(url: URL) async throws -> PodcastShow {
        try await Self.loadShow(from: url, session: session, timeout: 25)
    }

    /// Fetches and parses an RSS feed. Used to read VTT and transcript metadata.
    static func loadShow(from url: URL, session: URLSession = .shared, timeout: TimeInterval = 20) async throws -> PodcastShow {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("WavPubCompanion/0.1 (iOS podcast client)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/rss+xml, application/xml, text/xml, */*", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw FeedError.http((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        // Some feeds return an HTML block page with HTTP 200.
        let prefix = String(data: data.prefix(400), encoding: .utf8)?.lowercased() ?? ""
        guard prefix.contains("<rss") || prefix.contains("<feed") || prefix.contains("<?xml") else {
            throw FeedError.notAFeed
        }
        let delegate = RSSParserDelegate()
        delegate.currentFeedURL = normalizeFeedURL(url.absoluteString)
        guard let show = delegate.parse(data: data), !show.episodes.isEmpty else {
            throw FeedError.notAFeed
        }
        return show
    }

    static func normalizeFeedURL(_ raw: String) -> String {
        var value = raw.trimmed
        if value.isEmpty { return value }
        if !value.lowercased().hasPrefix("http://") && !value.lowercased().hasPrefix("https://") {
            value = "https://" + value
        }
        return value
    }

    static func friendlyMessage(_ error: Error) -> String {
        if let catalogError = error as? WavPubCatalogError {
            return catalogError.errorDescription ?? "声湃请求失败"
        }
        if let feedError = error as? FeedError { return feedError.message }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorTimedOut: return "请求超时，请检查网络后重试"
            case NSURLErrorNotConnectedToInternet: return "当前没有网络连接"
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost: return "无法连接该 RSS 地址"
            default: break
            }
        }
        return "RSS 解析失败：\(error.localizedDescription)"
    }

    enum FeedError: Error {
        case invalidURL, notAFeed, http(Int)

        var message: String {
            switch self {
            case .invalidURL: return "请输入有效的 http(s) RSS 地址"
            case .notAFeed: return "该地址不是可解析的播客 RSS（可能需要代理或受地区限制）"
            case .http(let code): return "RSS 请求失败（HTTP \(code)）"
            }
        }
    }

}
