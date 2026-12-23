import SwiftUI

enum SearchDuration: String, CaseIterable, Identifiable {
    case any
    case halfHour
    case oneHour
    case overHour

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: return "不限时长"
        case .halfHour: return "30 分钟内"
        case .oneHour: return "1 小时内"
        case .overHour: return "1 小时以上"
        }
    }

    var maxdur: Int? {
        switch self {
        case .halfHour: return 1800
        case .oneHour: return 3600
        default: return nil
        }
    }

    var mindur: Int? {
        switch self {
        case .overHour: return 3600
        default: return nil
        }
    }
}

private enum SearchDestination: Identifiable {
    case episode(Episode)
    case podcast(SearchPodcast)
    case brand(SearchBrand)

    var id: String {
        switch self {
        case .episode(let episode): return "episode-\(episode.cacheKey)"
        case .podcast(let podcast): return "podcast-\(podcast.id)"
        case .brand(let brand): return "brand-\(brand.id)"
        }
    }
}

struct SearchView: View {
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var catalog: CatalogStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    @FocusState private var searchFocused: Bool
    @StateObject private var engine = WavSearchStore()

    @State private var destination: SearchDestination?
    @State private var recentSearches: [String] = []
    @State private var submittedQuery = ""
    @State private var duration: SearchDuration = .any
    @State private var selectedCategory: String?
    @State private var visibleEpisodeCount = 8
    @State private var lastHandledExecutionToken = 0
    @State private var lastRequest: SearchRequest?

    private var query: String { appModel.searchQuery.trimmed }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    searchField
                    if submittedQuery.isEmpty {
                        suggestions
                    } else {
                        resultsContent
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .background(Color.wpBackground)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .toolbar(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { searchFocused = false }
                }
            }
            .sheet(item: $destination) { target in
                switch target {
                case .episode(let episode):
                    EpisodeDetailView(episode: episode)
                case .podcast(let podcast):
                    PodcastDetailView(showID: podcast.pubID, fallbackTitle: podcast.title)
                case .brand(let brand):
                    BrandDetailView(brandID: brand.id, fallbackName: brand.name, fallback: brand)
                }
            }
            .onAppear {
                recentSearches = RecentSearches.load()
                handleFocusRequest()
                consumeExternalSearch()
            }
            .onChange(of: appModel.searchFocusToken) { _, _ in handleFocusRequest() }
            .onChange(of: appModel.searchExecutionToken) { _, _ in consumeExternalSearch() }
            .onChange(of: appModel.searchQuery) { _, newValue in
                let trimmed = newValue.trimmed
                // Editing the text invalidates old results; a new search runs only on submit.
                if trimmed.isEmpty || trimmed != submittedQuery {
                    submittedQuery = ""
                    engine.reset()
                    visibleEpisodeCount = 8
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("搜索").font(.largeTitle.weight(.heavy)).foregroundStyle(Color.wpInk)
            Text("调用声湃搜索，按意思匹配节目与单集。")
                .font(.subheadline).foregroundStyle(Color.wpMuted)
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.wpPurple)
            TextField("搜单集、节目或主题", text: $appModel.searchQuery)
                .font(.subheadline)
                .foregroundStyle(Color.wpInk)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit { submitCurrentQuery() }
            if !appModel.searchQuery.isEmpty {
                Button {
                    appModel.searchQuery = ""
                    clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.wpFaint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")
            }
            if !query.isEmpty {
                Button {
                    submitCurrentQuery()
                } label: {
                    Text("搜索")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(Color.wpPurple, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(height: 48)
        .background(Color.wpCard, in: Capsule())
        .overlay(Capsule().strokeBorder(searchFocused ? Color.wpPurple.opacity(0.5) : Color.wpBorder, lineWidth: 1))
        .shadow(color: Color.wpShadow, radius: 12, x: 0, y: 5)
    }

    // MARK: Empty-query suggestions

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !query.isEmpty {
                Button {
                    submitCurrentQuery()
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "sparkle.magnifyingglass").foregroundStyle(Color.wpPurple)
                        Text("用声湃搜索「\(query)」").font(.subheadline.weight(.bold)).foregroundStyle(Color.wpInk).lineLimit(1)
                        Spacer()
                        Image(systemName: "arrow.right").font(.caption.weight(.bold)).foregroundStyle(Color.wpPurple)
                    }
                    .padding(13)
                    .background(Color.wpPurpleLight, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            if !recentSearches.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("最近搜索").font(.subheadline.weight(.bold)).foregroundStyle(Color.wpInk)
                        Spacer()
                        Button("清空") {
                            RecentSearches.clear()
                            recentSearches = []
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.wpPurple)
                        .buttonStyle(.plain)
                    }
                    FlowLayout(spacing: 8, lineSpacing: 8) {
                        ForEach(recentSearches, id: \.self) { term in
                            SuggestionChip(title: term) { runSearch(term) }
                        }
                    }
                }
            }

            if let chips = catalog.home?.searchChips, !chips.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("大家在搜").font(.subheadline.weight(.bold)).foregroundStyle(Color.wpInk)
                    FlowLayout(spacing: 8, lineSpacing: 8) {
                        ForEach(chips, id: \.self) { chip in
                            SuggestionChip(title: chip) { runSearch(chip) }
                        }
                    }
                }
            }

            Text("搜索由声湃提供，按意思匹配，不只对标题里的字。")
                .font(.caption2)
                .foregroundStyle(Color.wpFaint)
        }
    }

    // MARK: Results states

    @ViewBuilder
    private var resultsContent: some View {
        if engine.isLoading {
            VStack(spacing: 12) {
                ProgressView()
                Text("正在调用声湃搜索…").font(.subheadline).foregroundStyle(Color.wpMuted)
            }
            .frame(maxWidth: .infinity)
            .wpCard(padding: 26)
        } else if let message = engine.errorMessage {
            errorState(message)
        } else if let payload = engine.payload {
            resultsView(payload)
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
        }
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: engine.retryAfter != nil ? "hourglass" : "exclamationmark.triangle")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(Color.wpPurple.opacity(0.75))
            Text(engine.retryAfter != nil ? "搜索有点频繁" : "搜索暂时不可用")
                .font(.headline.weight(.bold)).foregroundStyle(Color.wpInk)
            Text(message)
                .font(.footnote).foregroundStyle(Color.wpMuted)
                .multilineTextAlignment(.center).lineSpacing(3)
            if let retryAt = engine.retryAt {
                SearchRetryButton(retryAt: retryAt) {
                    if let lastRequest { engine.search(lastRequest) }
                }
            } else {
                Button {
                    if let lastRequest { engine.search(lastRequest) }
                } label: {
                    Label("重试", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(filled: true))
            }
        }
        .frame(maxWidth: .infinity)
        .wpCard(padding: 22)
    }

    // MARK: Results

    @ViewBuilder
    private func resultsView(_ payload: SearchPayload) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Text(
                    payload.localFallback == true
                        ? "首页快照 · \(payload.podcasts.count) 档节目、\(payload.episodes.count) 期"
                        : "声湃搜索 · \(payload.podcasts.count) 档节目、\(payload.episodes.count) 期"
                )
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.wpMuted)
                if payload.stale == true, payload.notice == nil {
                    TagChip(
                        text: payload.localFallback == true ? "首页快照" : "缓存结果",
                        tint: .wpBody,
                        background: Color.wpChip
                    )
                }
            }
            if let notice = payload.notice, !notice.isEmpty {
                degradedNotice(payload, message: notice)
            }
            filterBar(payload)

            if let brand = payload.brand {
                BrandResultCard(brand: brand) { destination = .brand(brand) }
            }

            if !payload.podcasts.isEmpty {
                podcastsSection(payload.podcasts)
            }

            if !payload.episodes.isEmpty {
                episodesSection(payload)
            } else if payload.podcasts.isEmpty, payload.brand == nil {
                noResultsState(payload)
            }

            if !payload.rephrase.isEmpty {
                rephraseSection(payload.rephrase)
            }

            Text("结果来自声湃搜索。节目与品牌在客户端内打开，单集可直接播放。")
                .font(.caption2)
                .foregroundStyle(Color.wpFaint)
        }
    }

    private func degradedNotice(_ payload: SearchPayload, message: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(
                payload.localFallback == true ? "首页快照结果" : "缓存结果",
                systemImage: "clock.arrow.circlepath"
            )
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.wpWarning)
            Text(message)
                .font(.caption)
                .foregroundStyle(Color.wpBody)
                .lineSpacing(2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.wpWarnBgSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.wpWarning.opacity(0.18), lineWidth: 0.8)
        )
    }

    private func filterBar(_ payload: SearchPayload) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(SearchDuration.allCases) { option in
                        FilterChip(title: option.title, isSelected: duration == option) {
                            guard duration != option else { return }
                            duration = option
                            executeSearch()
                        }
                    }
                }
            }
            if !payload.facets.isEmpty || selectedCategory != nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        FilterChip(title: "全部分类", isSelected: selectedCategory == nil) {
                            guard selectedCategory != nil else { return }
                            selectedCategory = nil
                            executeSearch()
                        }
                        ForEach(payload.facets) { facet in
                            FilterChip(title: "\(facet.name) \(facet.count)", isSelected: selectedCategory == facet.code) {
                                selectedCategory = selectedCategory == facet.code ? nil : facet.code
                                executeSearch()
                            }
                        }
                        if let selectedCategory, !payload.facets.contains(where: { $0.code == selectedCategory }) {
                            FilterChip(title: selectedCategory, isSelected: true) {
                                self.selectedCategory = nil
                                executeSearch()
                            }
                        }
                    }
                }
            }
        }
    }

    private func podcastsSection(_ podcasts: [SearchPodcast]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("节目").font(.title3.weight(.heavy)).foregroundStyle(Color.wpInk)
                Text("\(podcasts.count) 档").font(.caption.weight(.semibold)).foregroundStyle(Color.wpPurple)
            }
            VStack(spacing: 10) {
                ForEach(podcasts) { podcast in
                    Button {
                        destination = .podcast(podcast)
                    } label: {
                        PodcastResultRow(podcast: podcast)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func episodesSection(_ payload: SearchPayload) -> some View {
        let episodes = payload.episodes
        let shown = min(visibleEpisodeCount, episodes.count)
        let remaining = max(0, episodes.count - shown)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("单集").font(.title3.weight(.heavy)).foregroundStyle(Color.wpInk)
                Text("\(episodes.count) 期").font(.caption.weight(.semibold)).foregroundStyle(Color.wpPurple)
            }
            VStack(spacing: 0) {
                ForEach(Array(episodes.prefix(shown).enumerated()), id: \.element.id) { index, episode in
                    EpisodeListRow(
                        episode: episode,
                        metaOverride: "\(episode.showTitle) · \(episode.dateText) · \(episode.durationText)",
                        onOpen: { destination = .episode(episode) },
                        onPlay: { coordinator.play(episode) }
                    )
                    if index < shown - 1 {
                        Divider().overlay(Color.wpBorder).padding(.leading, 67)
                    }
                }
            }
            .wpCard(padding: 12, radius: 18)
            if remaining > 0 {
                Button {
                    visibleEpisodeCount = min(episodes.count, visibleEpisodeCount + 20)
                } label: {
                    Text("再看 \(min(20, remaining)) 期").frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(filled: false))
            }
        }
    }

    private func noResultsState(_ payload: SearchPayload) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(Color.wpPurple.opacity(0.6))
            Text(payload.localFallback == true ? "首页快照暂无匹配" : "没有找到“\(payload.query)”")
                .font(.headline.weight(.bold))
                .foregroundStyle(Color.wpInk)
            Text(payload.localFallback == true
                 ? (payload.notice ?? "声湃搜索暂时繁忙，稍后会自动恢复完整搜索。")
                 : "换个说法试试，或者点下面的建议。")
                .font(.footnote).foregroundStyle(Color.wpMuted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .wpCard(padding: 22)
    }

    private func rephraseSection(_ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("换个问法").font(.subheadline.weight(.bold)).foregroundStyle(Color.wpInk)
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(items, id: \.self) { item in
                    SuggestionChip(title: item) { runSearch(item) }
                }
            }
        }
    }

    // MARK: Actions

    private func handleFocusRequest() {
        recentSearches = RecentSearches.load()
        if appModel.pendingSearchFocus {
            appModel.pendingSearchFocus = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                searchFocused = true
            }
        } else if !query.isEmpty {
            searchFocused = false
        }
    }

    private func consumeExternalSearch() {
        guard appModel.searchExecutionToken != lastHandledExecutionToken else { return }
        lastHandledExecutionToken = appModel.searchExecutionToken
        let term = appModel.searchQuery.trimmed
        guard !term.isEmpty else { return }
        submittedQuery = term
        duration = .any
        selectedCategory = nil
        visibleEpisodeCount = 8
        searchFocused = false
        recentSearches = RecentSearches.load()
        executeSearch()
    }

    private func submitCurrentQuery() {
        let term = query
        guard !term.isEmpty else { return }
        RecentSearches.add(term)
        recentSearches = RecentSearches.load()
        searchFocused = false
        submittedQuery = term
        duration = .any
        selectedCategory = nil
        visibleEpisodeCount = 8
        executeSearch()
    }

    private func runSearch(_ term: String) {
        let cleaned = term.trimmed
        guard !cleaned.isEmpty else { return }
        appModel.searchQuery = cleaned
        RecentSearches.add(cleaned)
        recentSearches = RecentSearches.load()
        searchFocused = false
        submittedQuery = cleaned
        duration = .any
        selectedCategory = nil
        visibleEpisodeCount = 8
        executeSearch()
    }

    private func executeSearch() {
        let term = submittedQuery.trimmed
        guard !term.isEmpty else { return }
        visibleEpisodeCount = 8
        let request = SearchRequest(q: term, maxdur: duration.maxdur, mindur: duration.mindur, cat: selectedCategory)
        lastRequest = request
        engine.search(request)
    }

    private func clearSearch() {
        submittedQuery = ""
        engine.reset()
        duration = .any
        selectedCategory = nil
        visibleEpisodeCount = 8
        lastRequest = nil
    }

}

// MARK: - Search components

private struct SearchRetryButton: View {
    let retryAt: Date
    let action: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, Int(ceil(retryAt.timeIntervalSince(context.date))))
            VStack(spacing: 12) {
                Text(remaining > 0 ? "约 \(remaining) 秒后可重试" : "可以重新搜索了")
                    .font(.caption)
                    .foregroundStyle(Color.wpFaint)
                Button(action: action) {
                    Label("重试", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(filled: true))
                .disabled(remaining > 0)
                .opacity(remaining > 0 ? 0.55 : 1)
            }
        }
    }
}

private struct SuggestionChip: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color.wpBody)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.wpCard, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.wpBorder, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }
}

private struct FilterChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? .white : Color.wpBody)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(isSelected ? Color.wpPurple : Color.wpCard, in: Capsule())
                .overlay(Capsule().strokeBorder(isSelected ? Color.clear : Color.wpBorder, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }
}

private struct PodcastResultRow: View {
    let podcast: SearchPodcast

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CoverImage(urlString: podcast.cover, initial: podcast.initial, width: 180, cornerRadius: 14)
                .frame(width: 62, height: 62)
            VStack(alignment: .leading, spacing: 4) {
                Text(podcast.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.wpInk)
                    .lineLimit(1)
                if !podcast.line.isEmpty {
                    Text(podcast.line)
                        .font(.caption)
                        .foregroundStyle(Color.wpBody)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .lineSpacing(2)
                }
                HStack(spacing: 6) {
                    Text("\(podcast.episodes) 期").font(.caption2.weight(.semibold)).foregroundStyle(Color.wpPurple)
                    Text("· 查看节目").font(.caption2).foregroundStyle(Color.wpFaint)
                }
            }
            Spacer(minLength: 2)
            Image(systemName: "arrow.up.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.wpPurple.opacity(0.65))
                .padding(.top, 4)
        }
        .wpCard(padding: 12, radius: 18)
    }
}

private struct BrandResultCard: View {
    let brand: SearchBrand
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("相关品牌", systemImage: "building.2").font(.caption.weight(.bold)).foregroundStyle(Color.wpPurple)
                Spacer()
                Button("品牌页 →", action: onOpen)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.wpPurple)
                    .buttonStyle(.plain)
            }
            Text(brand.name).font(.title3.weight(.heavy)).foregroundStyle(Color.wpInk)
            Text("近 90 天提及 \(brand.mentions) 次 · \(brand.podcasts) 档节目\(brand.ads > 0 ? " · 商业合作 \(brand.ads) 期" : "")")
                .font(.caption).foregroundStyle(Color.wpMuted)
            HStack(spacing: 6) {
                TagChip(text: "正面 \(brand.pos)", tint: Color.wpSuccess, background: Color.wpSuccessBg)
                TagChip(text: "中性 \(brand.neu)", tint: .wpBody, background: Color.wpChip)
                TagChip(text: "负面 \(brand.neg)", tint: Color.wpDanger, background: Color.wpDangerBg)
            }
            if !brand.top.isEmpty {
                Text("聊它最多：\(brand.top.map(\.title).joined(separator: "、"))")
                    .font(.caption).foregroundStyle(Color.wpBody).lineLimit(1)
            }
            if !brand.lastNote.isEmpty {
                Text("最近提及：\(brand.lastNote)")
                    .font(.caption).foregroundStyle(Color.wpMuted).lineLimit(2).lineSpacing(2)
            }
        }
        .wpCard(padding: 15, radius: 18)
    }
}
