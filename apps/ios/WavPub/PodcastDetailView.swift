import SwiftUI

/// Native podcast page opened from search results (and brand pages), backed by
/// the public wav.pub show page directly from the app. Everything stays
/// in the client; only the "full page" fallback uses in-app Safari.
struct PodcastDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var coordinator: PlaybackCoordinator
    @EnvironmentObject private var metadataResolver: EpisodeMetadataResolver
    @EnvironmentObject private var account: WavPubAccountStore

    let showID: String
    var fallbackTitle: String? = nil

    @State private var payload: PodcastPagePayload?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var expandedIntro = false
    @State private var selectedEpisode: Episode?
    @State private var brandRef: BrandRef?
    @State private var showFullPlayer = false

    private var show: PodcastPageInfo? { payload?.show }
    private var episodes: [Episode] { payload?.episodes ?? [] }
    private var pageURL: URL? {
        URL(string: "https://wav.pub\(show?.url ?? "/p/\(showID)")")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let show, let payload {
                        header(show)
                        introCard(show)
                        actionButtons
                        if hasAIContent(show) {
                            aiCard(show, meta: payload)
                        }
                        episodesSection(show, payload: payload)
                        if !show.mentions.isEmpty {
                            mentionsSection(show.mentions)
                        }
                        if !show.platforms.isEmpty {
                            platformsSection(show.platforms)
                        }
                    } else if let errorMessage {
                        errorState(errorMessage)
                    } else {
                        loadingState
                    }
                }
                .padding(20)
                .padding(.bottom, 28)
            }
            .background(Color.wpBackground)
            .navigationTitle(show?.title ?? fallbackTitle ?? "节目")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .task(id: showID) {
                await load()
            }
            .sheet(item: $selectedEpisode) { episode in
                EpisodeDetailView(episode: episode)
            }
            .sheet(item: $brandRef) { ref in
                AnyView(BrandDetailView(brandID: ref.id, fallbackName: ref.name))
            }
            .fullScreenCover(isPresented: $showFullPlayer) {
                FullPlayerView()
            }
        }
    }

    // MARK: States

    private var loadingState: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("加载节目…").font(.footnote).foregroundStyle(Color.wpMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .wpCard(padding: 18)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(Color.wpPurple.opacity(0.7))
            Text(fallbackTitle ?? "节目加载失败")
                .font(.headline.weight(.bold)).foregroundStyle(Color.wpInk).lineLimit(2).multilineTextAlignment(.center)
            Text(message).font(.footnote).foregroundStyle(Color.wpMuted).multilineTextAlignment(.center).lineSpacing(3)
            HStack(spacing: 10) {
                Button {
                    Task { await load(force: true) }
                } label: {
                    Label("重试", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(filled: true))
                Button {
                    if let pageURL { InAppBrowser.present(pageURL) }
                } label: {
                    Label("应用内 Safari", systemImage: "safari").frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(filled: false))
            }
        }
        .frame(maxWidth: .infinity)
        .wpCard(padding: 22)
    }

    // MARK: Header & intro

    private func header(_ show: PodcastPageInfo) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top, spacing: 14) {
                CoverImage(urlString: show.cover, initial: show.initial, width: 420, cornerRadius: 18)
                    .frame(width: 102, height: 102)
                VStack(alignment: .leading, spacing: 5) {
                    Text(show.title)
                        .font(.title3.weight(.heavy))
                        .foregroundStyle(Color.wpInk)
                        .fixedSize(horizontal: false, vertical: true)
                    let byline = [show.author, show.sinceText].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !byline.isEmpty {
                        Text(byline).font(.footnote.weight(.semibold)).foregroundStyle(Color.wpPurple).lineLimit(2)
                    }
                    Text("\(show.episodesCount) 期\(show.latestText.isEmpty ? "" : " · 最近更新 \(show.latestText)")")
                        .font(.caption).foregroundStyle(Color.wpMuted)
                }
            }
            FlowLayout(spacing: 7, lineSpacing: 7) {
                ForEach(show.categories.prefix(3), id: \.url) { category in
                    TagChip(text: category.l2.isEmpty ? category.l1 : category.l2)
                }
            }
        }
    }

    private func introCard(_ show: PodcastPageInfo) -> some View {
        let text = show.introFull.isEmpty ? (show.intro.isEmpty ? show.blurb : show.intro) : show.introFull
        return Group {
            if !text.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(text)
                        .font(.footnote)
                        .foregroundStyle(Color.wpBody)
                        .lineSpacing(4)
                        .lineLimit(expandedIntro ? nil : 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if text.count > 110 {
                        Button(expandedIntro ? "收起" : "展开全部") {
                            withAnimation(.easeInOut(duration: 0.2)) { expandedIntro.toggle() }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.wpPurple)
                        .buttonStyle(.plain)
                    }
                }
                .wpCard(padding: 15, radius: 18)
            }
        }
    }

    // MARK: Actions

    private var actionButtons: some View {
        Button {
            if let first = episodes.first { play(first) }
        } label: {
            Label("播放最新一期", systemImage: "play.fill").frame(maxWidth: .infinity)
        }
        .buttonStyle(PillButtonStyle(filled: true))
        .disabled(episodes.isEmpty)
        .opacity(episodes.isEmpty ? 0.6 : 1)
    }

    // MARK: AI card

    private func hasAIContent(_ show: PodcastPageInfo) -> Bool {
        !show.ai.positioning.isEmpty || !show.ai.who.isEmpty || !show.ai.style.isEmpty
            || !show.ai.focus.isEmpty || !show.fitCats.isEmpty || show.school != nil
    }

    private func aiCard(_ show: PodcastPageInfo, meta: PodcastPagePayload) -> some View {
        sectionCard(title: "AI 看这档节目", icon: "sparkles") {
            VStack(alignment: .leading, spacing: 10) {
                if !show.ai.positioning.isEmpty { aiRow("定位", show.ai.positioning) }
                if !show.ai.audience.isEmpty { aiRow("听众", show.ai.audience) }
                if !show.ai.who.isEmpty { aiRow("适合谁", show.ai.who) }
                if !show.ai.style.isEmpty { aiRow("风格", show.ai.style) }
                if !show.ai.focus.isEmpty { aiRow("聚焦", show.ai.focus) }
                if let school = show.school, !school.label.isEmpty {
                    aiRow("偏派", school.label + (school.note.isEmpty ? "" : "：\(school.note)"))
                }
                if !show.fitCats.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("适合投放").font(.caption.weight(.bold)).foregroundStyle(Color.wpPurple)
                        FlowLayout(spacing: 7, lineSpacing: 7) {
                            ForEach(show.fitCats, id: \.self) { item in
                                TagChip(text: item, tint: .wpBody, background: Color.wpChip)
                            }
                        }
                    }
                }
            }
        }
    }

    private func aiRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label).font(.caption.weight(.bold)).foregroundStyle(Color.wpPurple).frame(width: 44, alignment: .leading)
            Text(value).font(.footnote).foregroundStyle(Color.wpBody).lineSpacing(3)
        }
    }

    // MARK: Episodes

    private func episodesSection(_ show: PodcastPageInfo, payload: PodcastPagePayload) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("最新单集").font(.title3.weight(.heavy)).foregroundStyle(Color.wpInk)
                Text("共 \(show.episodesCount) 期").font(.caption.weight(.semibold)).foregroundStyle(Color.wpPurple)
                Spacer()
            }
            if episodes.isEmpty {
                Text("暂时没有可显示的单集，可在应用内 Safari 打开完整节目页。")
                    .font(.footnote).foregroundStyle(Color.wpMuted)
                    .wpCard(padding: 14)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(episodes.enumerated()), id: \.element.id) { index, episode in
                        EpisodeListRow(
                            episode: episode,
                            metaOverride: "\(episode.dateText) · \(episode.durationText)",
                            onOpen: { selectedEpisode = episode },
                            onPlay: { play(episode) }
                        )
                        if index < episodes.count - 1 {
                            Divider().overlay(Color.wpBorder).padding(.leading, 67)
                        }
                    }
                }
                .wpCard(padding: 12, radius: 18)
                Text(payload.pages > 1 ? "这里显示最新 \(episodes.count) 期；可到完整节目页翻看更早内容。" : "节目单集由声湃提供。")
                    .font(.caption2).foregroundStyle(Color.wpFaint).lineSpacing(2)
            }
            Button {
                if let pageURL { InAppBrowser.present(pageURL) }
            } label: {
                Label("应用内 Safari 查看完整节目页", systemImage: "safari").frame(maxWidth: .infinity)
            }
            .buttonStyle(PillButtonStyle(filled: false))
        }
    }

    // MARK: Mentions & platforms

    private func mentionsSection(_ mentions: [PodcastPageMention]) -> some View {
        sectionCard(title: "节目里常提到", icon: "number") {
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(mentions) { mention in
                    Button {
                        if let ref = brandRef(from: mention.url, name: mention.name) {
                            brandRef = ref
                        } else if let url = URL(string: "https://wav.pub\(mention.url)") {
                            InAppBrowser.present(url)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(mention.name).font(.caption.weight(.semibold)).foregroundStyle(Color.wpPurpleDeep)
                            if mention.count > 0 {
                                Text("\(mention.count)").font(.caption2.weight(.bold).monospacedDigit()).foregroundStyle(Color.wpPurple)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.wpPurpleLight, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func platformsSection(_ platforms: [PodcastPagePlatform]) -> some View {
        sectionCard(title: "在哪里听", icon: "antenna.radiowaves.left.and.right") {
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(platforms, id: \.url) { platform in
                    Button {
                        if let url = URL(string: platform.url) { InAppBrowser.present(url) }
                    } label: {
                        Label("\(platform.label)（应用内 Safari）", systemImage: "arrow.up.right.square")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.wpPurple)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color.wpBackground, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.wpBorder, lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func sectionCard<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.footnote.weight(.bold)).foregroundStyle(Color.wpPurple)
                Text(title).font(.headline.weight(.bold)).foregroundStyle(Color.wpInk)
            }
            content()
        }
        .wpCard(padding: 16)
    }

    // MARK: Actions & loading

    private func load(force: Bool = false) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let page = try await metadataResolver.fetchPodcastPage(showID: showID, force: force)
            payload = page
            await account.ensureProgress(for: page.episodes)
        } catch {
            errorMessage = "无法加载节目：\(FeedStore.friendlyMessage(error))"
        }
    }

    private func play(_ episode: Episode) {
        coordinator.play(episode, openPlayer: false)
        showFullPlayer = true
    }

    private func brandRef(from url: String, name: String) -> BrandRef? {
        guard let range = url.range(of: "/brands/") else { return nil }
        let value = String(url[range.upperBound...]).split(separator: "/").first.map(String.init) ?? ""
        return value.isEmpty ? nil : BrandRef(id: value, name: name)
    }
}
