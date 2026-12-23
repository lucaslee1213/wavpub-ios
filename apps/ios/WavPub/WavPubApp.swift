import SwiftUI
import UIKit

@main
struct WavPubApp: App {
    @StateObject private var catalog: CatalogStore
    @StateObject private var feeds: FeedStore
    @StateObject private var appModel: AppModel
    @StateObject private var settings: SettingsStore
    @StateObject private var downloads: DownloadManager
    @StateObject private var player: PlayerModel
    @StateObject private var transcripts: TranscriptStore
    @StateObject private var metadataResolver: EpisodeMetadataResolver
    @StateObject private var account: WavPubAccountStore
    @StateObject private var coordinator: PlaybackCoordinator

    init() {
        URLCache.shared = URLCache(memoryCapacity: 64 * 1024 * 1024, diskCapacity: 256 * 1024 * 1024, diskPath: "wavpub-images")
        let settings = SettingsStore()
        let downloads = DownloadManager()
        let resolver = EpisodeMetadataResolver()
        let account = WavPubAccountStore()
        let appModel = AppModel()
        let player = PlayerModel(downloads: downloads, settings: settings)
        let transcripts = TranscriptStore(player: player, downloads: downloads, settings: settings, metadataResolver: resolver)
        let coordinator = PlaybackCoordinator(player: player, appModel: appModel, account: account, metadataResolver: resolver)
        player.onEpisodeStarted = { [weak transcripts] episode, localURL in
            transcripts?.handleEpisodeStarted(episode, localURL: localURL)
        }
        player.onPlaybackProgress = { [weak account] episode, position, duration, finished in
            account?.reportProgress(episode: episode, position: position, duration: duration, finished: finished)
        }
        _settings = StateObject(wrappedValue: settings)
        _downloads = StateObject(wrappedValue: downloads)
        _player = StateObject(wrappedValue: player)
        _transcripts = StateObject(wrappedValue: transcripts)
        _metadataResolver = StateObject(wrappedValue: resolver)
        _account = StateObject(wrappedValue: account)
        _appModel = StateObject(wrappedValue: appModel)
        _coordinator = StateObject(wrappedValue: coordinator)
        _catalog = StateObject(wrappedValue: CatalogStore())
        _feeds = StateObject(wrappedValue: FeedStore())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(catalog)
                .environmentObject(feeds)
                .environmentObject(appModel)
                .environmentObject(settings)
                .environmentObject(downloads)
                .environmentObject(player)
                .environmentObject(player.clock)
                .environmentObject(transcripts)
                .environmentObject(metadataResolver)
                .environmentObject(account)
                .environmentObject(coordinator)
                .preferredColorScheme(settings.preferredColorScheme)
                .tint(.wpPurple)
        }
    }
}
