#if DEBUG
import Foundation

extension Notification.Name {
    static let wavpubDebugPlayDetail = Notification.Name("wavpub.debug.playDetail")
    static let wavpubDebugOpenShow = Notification.Name("wavpub.debug.openShow")
    static let wavpubDebugSpeedPicker = Notification.Name("wavpub.debug.speedPicker")
    static let wavpubDebugEpisodeFromPlayer = Notification.Name("wavpub.debug.episodeFromPlayer")
}

/// Debug-only launch automation used for simulator verification and screenshots.
/// Enabled only when the WAVPUB_AUTOMATION environment variable is present.
@MainActor
enum DebugAutomation {
    static func runIfNeeded(appModel: AppModel, feeds: FeedStore, catalog: CatalogStore, player: PlayerModel, coordinator: PlaybackCoordinator, account: WavPubAccountStore, metadataResolver: EpisodeMetadataResolver) async {
        guard let mode = ProcessInfo.processInfo.environment["WAVPUB_AUTOMATION"] else { return }
        if mode == "player-restored" {
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            appModel.showingPlayer = true
            return
        }
        if mode.hasPrefix("home-") {
            appModel.selectedTab = .discover
            appModel.homeScrollTarget = String(mode.dropFirst("home-".count))
            return
        }
        switch mode {
        case "episode-detail":
            for _ in 0..<30 {
                if let hero = catalog.home?.hero {
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    appModel.presentedEpisode = hero
                    return
                }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        case "vtt-unsubscribed":
            // Verifies reading RSS VTT for an episode that is NOT subscribed:
            // remove the ON AIR subscription, then play a home-page-style episode
            // (no feedURL / transcriptURL attached) through the normal coordinator.
            for show in feeds.shows where show.feedURL.contains("onair") || show.title.contains("正在播放") {
                feeds.removeFeed(feedURL: show.feedURL)
            }
            let episodeID = ProcessInfo.processInfo.environment["WAVPUB_EPISODE_ID"] ?? "WPTK_ZPbrag2vafAPcOSI"
            if let payload = try? await metadataResolver.fetchDetail(episodeID: episodeID) {
                var ep = payload.episode
                ep.feedURL = nil
                ep.transcriptURL = nil
                ep.chaptersURL = nil
                ep.rssGUID = nil
                coordinator.play(ep, openPlayer: false)
                try? await Task.sleep(nanoseconds: 900_000_000)
                appModel.autoOpenLyrics = true
                appModel.showingPlayer = true
            }

        case "login":
            appModel.selectedTab = .library
            try? await Task.sleep(nanoseconds: 900_000_000)
            appModel.showLoginSheet = true
        case "account-resume", "account-finish":
            for _ in 0..<40 where !(account.isLoggedIn && account.lastSyncAt != nil) {
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            guard account.isLoggedIn else { return }
            let onair = "https://proxy.wavpub.com/onair.xml"
            if !feeds.shows.contains(where: { $0.feedURL == onair }) {
                _ = try? await feeds.addFeed(urlString: onair)
            }
            for _ in 0..<30 {
                if let episode = feeds.shows.first(where: { $0.feedURL == onair })?.episodes.first(where: { $0.hasRSSVTT }) {
                    coordinator.play(episode, openPlayer: mode == "account-resume")
                    if mode == "account-resume" {
                        try? await Task.sleep(nanoseconds: 2_500_000_000)
                        player.skipForward()
                        return
                    }
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    await account.addToQueue(episode)
                    let duration = Double(episode.durationSec)
                    if duration > 2 {
                        player.seek(to: duration - 0.6)
                    }
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    appModel.selectedTab = .library
                    return
                }
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
        case "search-open":
            appModel.openSearch()
        case "episode-detail-show":
            for _ in 0..<30 {
                if let hero = catalog.home?.hero {
                    appModel.presentedEpisode = hero
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    NotificationCenter.default.post(name: .wavpubDebugOpenShow, object: nil)
                    return
                }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        case "episode-detail-play":
            for _ in 0..<30 {
                if let hero = catalog.home?.hero {
                    appModel.presentedEpisode = hero
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    NotificationCenter.default.post(name: .wavpubDebugPlayDetail, object: nil)
                    return
                }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        case "category-page":
            let code = ProcessInfo.processInfo.environment["WAVPUB_CATEGORY_CODE"] ?? "CN03"
            for _ in 0..<30 {
                if let match = catalog.home?.categories.first(where: { $0.code == code }) {
                    appModel.presentedCategory = match
                    return
                }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            appModel.presentedCategory = PodcastCategory(code: code, name: "科技与数字社会", count: 8235, url: "/c/\(code)")
        case "podcast-page":
            appModel.presentedPodcast = PodcastRef(
                id: ProcessInfo.processInfo.environment["WAVPUB_SHOW_ID"] ?? "bianjiaoliao",
                title: "AI 边角料"
            )
        case "brand-page":
            appModel.presentedBrand = BrandRef(
                id: ProcessInfo.processInfo.environment["WAVPUB_BRAND_ID"] ?? "bf5e7cd5-7479-490f-b831-545610caa058",
                name: "AI"
            )
        case "inapp-safari":
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if let url = URL(string: "https://wav.pub/brands") { InAppBrowser.present(url) }
        case "categories":
            appModel.selectedTab = .categories
        case "search":
            appModel.search("AI")
        case "search-query":
            appModel.search(ProcessInfo.processInfo.environment["WAVPUB_SEARCH_QUERY"] ?? "AI")
        case "library":
            appModel.libraryPath = []
            appModel.selectedTab = .library
        case "settings":
            appModel.libraryPath = [.settings]
            appModel.selectedTab = .library
        case "about":
            appModel.libraryPath = [.about]
            appModel.selectedTab = .library
        case "lyrics-vtt", "player-vtt", "player-speed", "player-episode", "lyrics-local", "player-local":
            let wantsLocal = mode.hasSuffix("local")
            var feed = wantsLocal ? "https://proxy.wavpub.com/caffebreve.xml" : "https://proxy.wavpub.com/onair.xml"
            if let override = ProcessInfo.processInfo.environment["WAVPUB_FEED_URL"], !override.isEmpty {
                feed = override
                for _ in 0..<10 where !feeds.shows.contains(where: { $0.feedURL == feed }) {
                    _ = try? await feeds.addFeed(urlString: feed)
                    if feeds.shows.contains(where: { $0.feedURL == feed }) { break }
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
            }
            for _ in 0..<40 {
                if let show = feeds.shows.first(where: { $0.feedURL == feed }) {
                    let episode = show.episodes.first(where: { wantsLocal ? (!$0.hasRSSVTT || ProcessInfo.processInfo.environment["WAVPUB_FEED_URL"] != nil) : $0.hasRSSVTT })
                    if let episode {
                        player.play(episode)
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                        appModel.autoOpenLyrics = mode.hasPrefix("lyrics")
                        appModel.showingPlayer = true
                        if mode == "player-speed" {
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 4_000_000_000)
                                NotificationCenter.default.post(name: .wavpubDebugSpeedPicker, object: nil)
                            }
                        }
                        if mode == "player-episode" {
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 5_000_000_000)
                                NotificationCenter.default.post(name: .wavpubDebugEpisodeFromPlayer, object: nil)
                            }
                        }
                        return
                    }
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        default:
            break
        }
    }
}
#endif
