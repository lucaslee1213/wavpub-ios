import SwiftUI

struct RootView: View {
    @EnvironmentObject private var catalog: CatalogStore
    @EnvironmentObject private var feeds: FeedStore
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var player: PlayerModel
    @EnvironmentObject private var account: WavPubAccountStore
    @EnvironmentObject private var metadataResolver: EpisodeMetadataResolver
    @EnvironmentObject private var coordinator: PlaybackCoordinator
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $appModel.selectedTab) {
            Tab("发现", systemImage: "sparkles", value: AppTab.discover) {
                HomeView()
            }
            Tab("分类", systemImage: "square.grid.2x2.fill", value: AppTab.categories) {
                CategoriesView()
            }
            Tab("搜索", systemImage: "magnifyingglass", value: AppTab.search) {
                SearchView()
            }
            Tab("我的", systemImage: "person.crop.circle.fill", value: AppTab.library) {
                LibraryView()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: player.currentEpisode != nil) {
            MiniPlayerBar()
        }
        .fullScreenCover(isPresented: $appModel.showingPlayer) {
            FullPlayerView()
        }
        .sheet(item: $appModel.presentedEpisode) { episode in
            EpisodeDetailView(episode: episode)
        }
        .sheet(item: $appModel.presentedPodcast) { ref in
            PodcastDetailView(showID: ref.id, fallbackTitle: ref.title)
        }
        .sheet(item: $appModel.presentedBrand) { ref in
            BrandDetailView(brandID: ref.id, fallbackName: ref.name)
        }
        .sheet(item: $appModel.presentedCategory) { category in
            NavigationStack {
                CategoryDetailView(category: category)
            }
        }
        .task {
            #if DEBUG
            if ProcessInfo.processInfo.environment["WAVPUB_AUTOMATION"] != nil {
                Task { await catalog.refresh() }
                Task { await account.bootstrap() }
                await DebugAutomation.runIfNeeded(appModel: appModel, feeds: feeds, catalog: catalog, player: player, coordinator: coordinator, account: account, metadataResolver: metadataResolver)
                return
            }
            #endif
            let accountBoot = Task { await account.bootstrap() }
            await catalog.refresh()
            await accountBoot.value
            // Pull synced listening state for home episodes.
            await account.ensureProgress(for: catalog.allEpisodes)
        }
        .onChange(of: account.isLoggedIn) { _, loggedIn in
            if loggedIn {
                Task {
                    await account.ensureProgress(for: catalog.allEpisodes)
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                player.reportNow()
            } else if phase == .active, account.isLoggedIn {
                Task {
                    await account.pullState()
                }
            }
        }
    }
}

struct MiniPlayerBar: View {
    @EnvironmentObject private var player: PlayerModel
    @EnvironmentObject private var appModel: AppModel
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        if let episode = player.currentEpisode {
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    CoverImage(urlString: episode.cover, initial: episode.initial, width: 96, cornerRadius: 9)
                        .frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(episode.title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.wpInk)
                            .lineLimit(1)
                        Text(player.isPlaying ? episode.showTitle : "已暂停 · \(episode.showTitle)")
                            .font(.caption2)
                            .foregroundStyle(Color.wpMuted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
                .onTapGesture { appModel.showingPlayer = true }

                Button {
                    player.togglePlayPause()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.wpInk)
                        .frame(width: 34, height: 34)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? "暂停" : "继续播放")
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 46)
        } else {
            EmptyView()
        }
    }
}
