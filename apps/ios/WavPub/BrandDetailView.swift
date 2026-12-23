import SwiftUI

/// Native brand radar page opened from search (and home radar). Backed by the
/// public wav.pub brand page directly from the app.
struct BrandDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var coordinator: PlaybackCoordinator
    @EnvironmentObject private var metadataResolver: EpisodeMetadataResolver
    @EnvironmentObject private var account: WavPubAccountStore

    let brandID: String
    var fallbackName: String? = nil
    var fallback: SearchBrand? = nil

    @State private var payload: BrandPagePayload?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var selectedEpisode: Episode?
    @State private var selectedPodcast: BrandTopPod?
    @State private var coBrand: BrandRef?
    @State private var showFullPlayer = false

    private var brand: BrandPageInfo? { payload?.brand }
    private var moments: [BrandPageMoment] { payload?.moments ?? [] }
    private var pageURL: URL? {
        URL(string: "https://wav.pub\(brand?.url ?? "/brands/\(brandID)")")
    }
    private var displayName: String {
        brand?.name ?? fallback?.name ?? fallbackName ?? "品牌"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let payload, let loadedBrand = brand {
                        header(loadedBrand, payload: payload)
                        if hasWeeklyData(payload) { weeklyCard(payload) }
                        if !payload.topPods.isEmpty { topPodsSection(payload.topPods) }
                        momentsSection(payload, brand: loadedBrand)
                        if !payload.co.isEmpty { coBrandsSection(payload.co) }
                        Button {
                            if let pageURL { InAppBrowser.present(pageURL) }
                        } label: {
                            Label("应用内 Safari 查看完整品牌页", systemImage: "safari").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PillButtonStyle(filled: false))

                        Text("提及统计、正负面判断与片段摘要由声湃 AI 识别，可能有误；点时间戳可直接从该处播放。")
                            .font(.caption2).foregroundStyle(Color.wpFaint).lineSpacing(2)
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
            .navigationTitle(displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .task(id: brandID) {
                await load()
            }
            .sheet(item: $selectedEpisode) { episode in
                EpisodeDetailView(episode: episode)
            }
            .sheet(item: $selectedPodcast) { podcast in
                if let showID = podcast.showID {
                    AnyView(PodcastDetailView(showID: showID, fallbackTitle: podcast.title))
                } else if let url = URL(string: podcast.url.hasPrefix("http") ? podcast.url : "https://wav.pub\(podcast.url)") {
                    AnyView(InAppPageFallback(url: url))
                } else {
                    EmptyView()
                }
            }
            .sheet(item: $coBrand) { ref in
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
            Text("加载品牌页…").font(.footnote).foregroundStyle(Color.wpMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .wpCard(padding: 18)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(Color.wpPurple.opacity(0.7))
            Text(displayName).font(.headline.weight(.bold)).foregroundStyle(Color.wpInk)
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

    // MARK: Header

    private func header(_ brand: BrandPageInfo, payload: BrandPagePayload) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("品牌雷达").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Color.wpPurple)
            Text(brand.name).font(.largeTitle.weight(.heavy)).foregroundStyle(Color.wpInk)
            if !payload.intro.isEmpty {
                Text(payload.intro).font(.subheadline).foregroundStyle(Color.wpBody).lineSpacing(4)
            }
            FlowLayout(spacing: 7, lineSpacing: 7) {
                TagChip(text: "近 \(payload.window) 天", tint: .wpPurple, background: .wpPurpleLight)
                TagChip(text: "提及 \(brand.mentions) 次", tint: .wpBody, background: Color.wpChip)
                TagChip(text: "\(brand.podcasts) 档节目", tint: .wpBody, background: Color.wpChip)
                if brand.ads > 0 {
                    TagChip(text: "商业合作 \(brand.ads) 期", tint: Color.wpWarning, background: Color.wpWarnBg)
                }
            }
            FlowLayout(spacing: 7, lineSpacing: 7) {
                if brand.pos > 0 { TagChip(text: "正面 \(brand.pos)", tint: Color.wpSuccess, background: Color.wpSuccessBg) }
                if brand.neu > 0 { TagChip(text: "中性 \(brand.neu)", tint: .wpBody, background: Color.wpChip) }
                if brand.neg > 0 { TagChip(text: "负面 \(brand.neg)", tint: Color.wpDanger, background: Color.wpDangerBg) }
            }
        }
    }

    private func hasWeeklyData(_ payload: BrandPagePayload) -> Bool {
        payload.weekly.contains { $0 > 0 }
    }

    private func weeklyCard(_ payload: BrandPagePayload) -> some View {
        let values = payload.weekly
        let peak = max(values.max() ?? 0, 1)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("近 \(values.count) 周提及走势").font(.caption.weight(.bold)).foregroundStyle(Color.wpMuted)
                Spacer()
                Text("峰值 \(peak) 次").font(.caption2).foregroundStyle(Color.wpFaint)
            }
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(index == values.count - 1 ? Color.wpPurple : Color.wpPurple.opacity(0.32))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(3, 38 * CGFloat(value) / CGFloat(peak)))
                }
            }
            .frame(height: 40, alignment: .bottom)
            HStack {
                Text(payload.weekFrom.isEmpty ? "较早" : payload.weekFrom).font(.caption2).foregroundStyle(Color.wpFaint)
                Spacer()
                Text("本周").font(.caption2).foregroundStyle(Color.wpFaint)
            }
        }
        .wpCard(padding: 14, radius: 16)
    }

    // MARK: Top podcasts

    private func topPodsSection(_ pods: [BrandTopPod]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("提及最多的节目").font(.title3.weight(.heavy)).foregroundStyle(Color.wpInk)
                Text("\(pods.count) 档").font(.caption.weight(.semibold)).foregroundStyle(Color.wpPurple)
            }
            VStack(spacing: 10) {
                ForEach(pods) { podcast in
                    Button {
                        openPodcast(podcast)
                    } label: {
                        HStack(alignment: .center, spacing: 11) {
                            CoverImage(urlString: podcast.cover, initial: podcast.initial.isEmpty ? String(podcast.title.prefix(1)) : podcast.initial, width: 120, cornerRadius: 12)
                                .frame(width: 48, height: 48)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(podcast.title).font(.footnote.weight(.bold)).foregroundStyle(Color.wpInk).lineLimit(1)
                                Text(podcast.countText.isEmpty ? "查看节目" : podcast.countText)
                                    .font(.caption2).foregroundStyle(Color.wpMuted).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Color.wpFaint)
                        }
                        .padding(11)
                        .background(Color.wpCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.wpBorder.opacity(0.8), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Moments

    private func momentsSection(_ payload: BrandPagePayload, brand: BrandPageInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("提及片段").font(.title3.weight(.heavy)).foregroundStyle(Color.wpInk)
                Text("最新 \(moments.count) 条").font(.caption.weight(.semibold)).foregroundStyle(Color.wpPurple)
            }
            if moments.isEmpty {
                Text("暂时没有可展示的提及片段。").font(.footnote).foregroundStyle(Color.wpMuted).wpCard(padding: 14)
            } else {
                ForEach(moments) { moment in
                    if let episode = moment.episode {
                        momentCard(moment, episode: episode)
                    }
                }
                if payload.more > moments.count {
                    Text("还有更早的提及，可在完整品牌页查看。")
                        .font(.caption2).foregroundStyle(Color.wpFaint)
                }
            }
        }
    }

    private func momentCard(_ moment: BrandPageMoment, episode: Episode) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                CoverImage(urlString: episode.cover, initial: episode.initial, width: 120, cornerRadius: 11)
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(episode.title)
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(Color.wpInk)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text("\(episode.showTitle) · \(episode.dateText)")
                        .font(.caption2).foregroundStyle(Color.wpMuted).lineLimit(1)
                }
                Spacer(minLength: 4)
                Button {
                    play(moment, episode: episode)
                } label: {
                    Label(moment.atText.isEmpty ? "播放" : moment.atText, systemImage: "play.fill")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(Color.wpPurple, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            if !moment.text.isEmpty {
                Text("“\(moment.text)”")
                    .font(.footnote)
                    .foregroundStyle(Color.wpBody)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 6) {
                if !moment.tag.isEmpty {
                    TagChip(text: moment.tag, tint: tagColor(moment.tagKind), background: tagBackground(moment.tagKind))
                }
                if !moment.atText.isEmpty {
                    Text("第 \(moment.atText) 处").font(.caption2).foregroundStyle(Color.wpFaint)
                }
                Spacer()
                Button("单集详情 →") {
                    selectedEpisode = episode
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.wpPurple)
                .buttonStyle(.plain)
            }
        }
        .wpCard(padding: 13, radius: 16)
    }

    private func tagColor(_ kind: String) -> Color {
        switch kind.lowercased() {
        case "pos", "positive": return Color.wpSuccess
        case "neg", "negative": return Color.wpDanger
        default: return .wpBody
        }
    }

    private func tagBackground(_ kind: String) -> Color {
        switch kind.lowercased() {
        case "pos", "positive": return Color.wpSuccessBg
        case "neg", "negative": return Color.wpDangerBg
        default: return Color.wpChip
        }
    }

    // MARK: Co-occurring brands

    private func coBrandsSection(_ brands: [BrandCo]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("常一起被提到").font(.title3.weight(.heavy)).foregroundStyle(Color.wpInk)
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(brands) { item in
                    Button {
                        if let id = item.brandID {
                            coBrand = BrandRef(id: id, name: item.name)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(item.name).font(.caption.weight(.semibold)).foregroundStyle(Color.wpPurpleDeep)
                            if item.count > 0 {
                                Text("\(item.count)").font(.caption2.weight(.bold).monospacedDigit()).foregroundStyle(Color.wpPurple)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.wpPurpleLight, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(item.brandID == nil)
                }
            }
        }
    }

    // MARK: Actions & loading

    private func openPodcast(_ podcast: BrandTopPod) {
        if podcast.showID != nil {
            selectedPodcast = podcast
        } else if let url = URL(string: podcast.url.hasPrefix("http") ? podcast.url : "https://wav.pub\(podcast.url)") {
            InAppBrowser.present(url)
        }
    }

    private func play(_ moment: BrandPageMoment, episode: Episode) {
        coordinator.play(episode, startAt: moment.at > 0 ? moment.at : nil, openPlayer: false)
        showFullPlayer = true
    }

    private func load(force: Bool = false) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let page = try await metadataResolver.fetchBrandPage(brandID: brandID, force: force)
            payload = page
            let episodes = page.moments.compactMap(\.episode)
            await account.ensureProgress(for: episodes)
        } catch {
            errorMessage = "无法加载品牌页：\(FeedStore.friendlyMessage(error))"
        }
    }
}

/// Small in-app fallback when a brand's top podcast has no native show id.
private struct InAppPageFallback: View {
    let url: URL

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "safari").font(.system(size: 32)).foregroundStyle(Color.wpPurple)
            Text("该节目需要在 Safari 中打开").font(.headline.weight(.bold)).foregroundStyle(Color.wpInk)
            Button {
                InAppBrowser.present(url)
            } label: {
                Label("应用内 Safari 打开", systemImage: "safari")
            }
            .buttonStyle(PillButtonStyle(filled: true))
        }
        .padding(24)
        .presentationDetents([.height(240)])
    }
}
