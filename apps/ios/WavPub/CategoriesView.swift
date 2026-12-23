import SwiftUI

struct CategoriesView: View {
    @EnvironmentObject private var catalog: CatalogStore

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("按分类逛").font(.largeTitle.weight(.heavy)).foregroundStyle(Color.wpInk)
                        Text("21 个分类，按单集内容归类。")
                            .font(.subheadline).foregroundStyle(Color.wpMuted)
                    }
                    .padding(.top, 8)

                    if let categories = catalog.home?.categories {
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(categories) { category in
                                NavigationLink(value: category) {
                                    CategoryCard(category: category)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .background(Color.wpBackground)
            .scrollIndicators(.hidden)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: PodcastCategory.self) { category in
                CategoryDetailView(category: category)
            }
        }
    }
}

private struct CategoryCard: View {
    let category: PodcastCategory

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                CategoryIconBadge(code: category.code, size: 38)
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.wpPurple.opacity(0.55))
                    .padding(.top, 3)
            }
            Text(category.name)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color.wpInk)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 38, alignment: .topLeading)
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(category.count.formatted())
                    .font(.title3.weight(.heavy).monospacedDigit())
                    .foregroundStyle(Color.wpPurple)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("期")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.wpPurple.opacity(0.8))
                Spacer(minLength: 0)
            }
            Text(category.code)
                .font(.caption2.weight(.bold).monospaced())
                .foregroundStyle(Color.wpFaint)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 148, alignment: .topLeading)
        .background(Color.wpCard, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.wpBorder, lineWidth: 0.8))
        .shadow(color: Color.wpShadow, radius: 10, x: 0, y: 4)
    }
}

/// Full category page backed by wav.pub's public category API: subcategories,
/// dark horses of the week and paginated episodes (20 per page).
struct CategoryDetailView: View {
    @EnvironmentObject private var coordinator: PlaybackCoordinator
    @EnvironmentObject private var metadataResolver: EpisodeMetadataResolver
    @EnvironmentObject private var account: WavPubAccountStore

    let category: PodcastCategory

    @State private var payload: CategoryPagePayload?
    @State private var episodes: [Episode] = []
    @State private var darkHorses: [Episode] = []
    @State private var subs: [CategorySub] = []
    @State private var selectedSub: String?
    @State private var page = 0
    @State private var total = 0
    @State private var hasMore = true
    @State private var darkWindow = 7
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var loadMoreError: String?
    @State private var selectedEpisode: Episode?
    @State private var requestID = UUID()

    private var activeName: String {
        if let sub = selectedSub, let match = subs.first(where: { $0.code == sub }) { return match.name }
        return payload?.cat2?.name ?? category.name
    }

    private var showPageURL: URL? {
        if let sub = selectedSub {
            return URL(string: "https://wav.pub/c/\(category.code)/\(sub)")
        }
        return URL(string: "https://wav.pub\(category.url)")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if !subs.isEmpty { subChips }
                if isLoading, episodes.isEmpty {
                    loadingCard
                } else if let errorMessage, episodes.isEmpty {
                    errorCard(errorMessage)
                } else {
                    if !darkHorses.isEmpty { darkHorsesSection }
                    episodesSection
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 30)
        }
        .background(Color.wpBackground)
        .scrollIndicators(.hidden)
        .navigationTitle(activeName)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: category.code) {
            await loadFirst(sub: nil)
        }
        .sheet(item: $selectedEpisode) { episode in
            EpisodeDetailView(episode: episode)
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                CategoryIconBadge(code: category.code, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(category.code)
                        .font(.caption.weight(.bold).monospaced())
                        .foregroundStyle(Color.wpPurple)
                    Text(activeName)
                        .font(.largeTitle.weight(.heavy))
                        .foregroundStyle(Color.wpInk)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
            }
            Text("共 \( (total > 0 ? total : category.count).formatted() ) 期 · 按发布时间从近到远，先看类目黑马。")
                .font(.subheadline)
                .foregroundStyle(Color.wpMuted)
                .lineSpacing(3)
        }
        .padding(.top, 2)
    }

    private var subChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                SubChip(title: "全部", count: nil, isSelected: selectedSub == nil) {
                    selectSub(nil)
                }
                ForEach(subs) { sub in
                    SubChip(title: sub.name, count: sub.count, isSelected: selectedSub == sub.code) {
                        selectSub(sub.code)
                    }
                }
            }
        }
    }

    // MARK: Dark horses

    private var darkHorsesSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("类目黑马").font(.title3.weight(.heavy)).foregroundStyle(Color.wpInk)
                Text(windowLabel(darkWindow)).font(.caption.weight(.semibold)).foregroundStyle(Color.wpPurple)
            }
            Text("\(windowLabel(darkWindow))里最突出的 \(darkHorses.count) 期，不按名气排。")
                .font(.caption).foregroundStyle(Color.wpMuted)
            VStack(spacing: 0) {
                ForEach(Array(darkHorses.enumerated()), id: \.element.id) { index, episode in
                    EpisodeListRow(
                        episode: episode,
                        metaOverride: "\(episode.showTitle) · \(episode.dateText) · \(episode.durationText)",
                        onOpen: { selectedEpisode = episode },
                        onPlay: { play(episode) }
                    )
                    if index < darkHorses.count - 1 {
                        Divider().overlay(Color.wpBorder).padding(.leading, 67)
                    }
                }
            }
            .wpCard(padding: 12, radius: 18)
        }
    }

    // MARK: Episodes

    private var episodesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(selectedSub == nil ? "最新单集" : activeName).font(.title3.weight(.heavy)).foregroundStyle(Color.wpInk)
                Text(episodes.isEmpty ? "共 \(total) 期" : "已加载 \(episodes.count) / \(total) 期")
                    .font(.caption.weight(.semibold)).foregroundStyle(Color.wpPurple)
                Spacer()
            }
            if loadMoreError != nil, !isLoadingMore {
                Button {
                    Task { await loadMore() }
                } label: {
                    Label("加载失败，点此重试", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(filled: false))
            }
            if episodes.isEmpty {
                Text("这一类暂时没有单集。")
                    .font(.footnote).foregroundStyle(Color.wpMuted)
                    .wpCard(padding: 16)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(episodes.enumerated()), id: \.element.id) { index, episode in
                        EpisodeListRow(
                            episode: episode,
                            metaOverride: "\(episode.showTitle) · \(episode.dateText) · \(episode.durationText)",
                            onOpen: { selectedEpisode = episode },
                            onPlay: { play(episode) }
                        )
                        if index < episodes.count - 1 {
                            Divider().overlay(Color.wpBorder).padding(.leading, 67)
                        }
                    }
                }
                .wpCard(padding: 12, radius: 18)

                if hasMore {
                    Button {
                        Task { await loadMore() }
                    } label: {
                        if isLoadingMore {
                            HStack(spacing: 8) { ProgressView(); Text("加载中…") }
                        } else {
                            Text("加载更多（下 20 期）")
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .buttonStyle(PillButtonStyle(filled: false))
                    .disabled(isLoadingMore)
                } else {
                    Text("已加载全部 \(episodes.count) 期")
                        .font(.caption2).foregroundStyle(Color.wpFaint)
                        .frame(maxWidth: .infinity)
                }
            }

            if let showPageURL {
                Button {
                    InAppBrowser.present(showPageURL)
                } label: {
                    Label("应用内 Safari 查看完整分类页", systemImage: "safari")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(filled: false))
            }
        }
    }

    private var loadingCard: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("加载分类内容…").font(.footnote).foregroundStyle(Color.wpMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .wpCard(padding: 18)
    }

    private func errorCard(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28, weight: .semibold)).foregroundStyle(Color.wpPurple.opacity(0.7))
            Text("分类加载失败").font(.headline.weight(.bold)).foregroundStyle(Color.wpInk)
            Text(message).font(.footnote).foregroundStyle(Color.wpMuted).multilineTextAlignment(.center).lineSpacing(3)
            HStack(spacing: 10) {
                Button {
                    Task { await loadFirst(sub: selectedSub, force: true) }
                } label: {
                    Label("重试", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(filled: true))
                if let showPageURL {
                    Button {
                        InAppBrowser.present(showPageURL)
                    } label: {
                        Label("应用内 Safari", systemImage: "safari").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PillButtonStyle(filled: false))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .wpCard(padding: 22)
    }

    // MARK: Actions & loading

    private func selectSub(_ code: String?) {
        guard selectedSub != code else { return }
        Task { await loadFirst(sub: code) }
    }

    private func loadFirst(sub: String?, force: Bool = false) async {
        let token = UUID()
        requestID = token
        selectedSub = sub
        isLoading = true
        isLoadingMore = false
        errorMessage = nil
        loadMoreError = nil
        page = 0
        hasMore = true
        episodes = []
        darkHorses = []
        do {
            let result = try await metadataResolver.fetchCategoryPage(cat1: category.code, cat2: sub, page: 1, force: force)
            guard requestID == token else { return }
            apply(result, replacing: true)
            isLoading = false
            await account.ensureProgress(for: result.episodes + result.darkHorses)
        } catch {
            guard requestID == token else { return }
            errorMessage = "无法加载分类：\(FeedStore.friendlyMessage(error))"
            isLoading = false
        }
    }

    private func loadMore() async {
        guard !isLoading, !isLoadingMore, hasMore else { return }
        let token = requestID
        let nextPage = page + 1
        let sub = selectedSub
        isLoadingMore = true
        loadMoreError = nil
        defer { if requestID == token { isLoadingMore = false } }
        do {
            let result = try await metadataResolver.fetchCategoryPage(cat1: category.code, cat2: sub, page: nextPage)
            guard requestID == token else { return }
            apply(result, replacing: false)
            await account.ensureProgress(for: result.episodes)
        } catch {
            guard requestID == token else { return }
            loadMoreError = FeedStore.friendlyMessage(error)
        }
    }

    private func apply(_ result: CategoryPagePayload, replacing: Bool) {
        payload = result
        subs = result.subs
        total = result.total
        page = result.page
        hasMore = result.hasMore
        darkWindow = result.darkWindow
        if replacing {
            episodes = result.episodes
            darkHorses = result.darkHorses
        } else {
            var seen = Set(episodes.map(\.cacheKey))
            for episode in result.episodes where seen.insert(episode.cacheKey).inserted {
                episodes.append(episode)
            }
            if !result.darkHorses.isEmpty { darkHorses = result.darkHorses }
        }
    }

    private func play(_ episode: Episode) {
        coordinator.play(episode)
    }

    private func windowLabel(_ days: Int) -> String {
        switch days {
        case 7: return "近一周"
        case 14: return "近两周"
        case 30: return "近一个月"
        case 90: return "近三个月"
        case 180: return "近半年"
        case 365: return "近一年"
        default: return "近期"
        }
    }
}

private struct SubChip: View {
    let title: String
    let count: Int?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.caption.weight(.semibold))
                if let count, count > 0 {
                    Text("\(count)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .opacity(0.75)
                }
            }
            .foregroundStyle(isSelected ? .white : Color.wpBody)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(isSelected ? Color.wpPurple : Color.wpCard, in: Capsule())
            .overlay(Capsule().strokeBorder(isSelected ? Color.clear : Color.wpBorder, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }
}
