import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var catalog: CatalogStore
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var coordinator: PlaybackCoordinator
    @EnvironmentObject private var account: WavPubAccountStore

    @State private var selectedEpisode: Episode?
    @State private var selectedBrandID: String?

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    if let home = catalog.home {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            homeHeader(home).id("home-top")
                            heroSection(home)
                            discoverSection(home).id("home-discover")
                            brandSection(home).id("home-brands")
                            latestSection(home).id("home-latest")
                            footer.id("home-footer")
                        }
                    } else {
                        VStack(spacing: 12) {
                            ProgressView()
                            Text("正在载入声湃首页…").font(.subheadline).foregroundStyle(Color.wpMuted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 500)
                    }
                }
                .task(id: appModel.homeScrollTarget) {
                    guard let target = appModel.homeScrollTarget else { return }
                    try? await Task.sleep(nanoseconds: 1_600_000_000)
                    proxy.scrollTo("home-\(target)", anchor: .top)
                }
            }
            .background(Color.wpBackground)
            .scrollIndicators(.hidden)
            .refreshable { await catalog.refresh(force: true) }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $selectedEpisode) { episode in
                EpisodeDetailView(episode: episode)
            }
        }
    }

    // MARK: Header + Hero

    private func homeHeader(_ home: HomePayload) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(colors: [.wpPurple, Color(hex: "#8a76d6")], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "waveform")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 0) {
                Text("声湃").font(.title3.weight(.heavy)).foregroundStyle(Color.wpInk)
                Text("发现值得听的中文播客").font(.caption2).foregroundStyle(Color.wpMuted)
            }
            Spacer()
            Text(home.greeting)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.wpPurple)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Color.wpPurpleLight, in: Capsule())
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private func heroSection(_ home: HomePayload) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let hero = home.hero {
                HeroEpisodeCard(
                    episode: hero,
                    greeting: "\(home.greeting)，先听这一期",
                    onOpen: { selectedEpisode = hero },
                    onPlay: { play(hero) }
                )
                .padding(.horizontal, 20)
                .padding(.top, 4)
            }

        }
        .padding(.top, 12)
        .padding(.bottom, 26)
    }

    // MARK: 今日发现

    private func discoverSection(_ home: HomePayload) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeading(
                title: "今日发现",
                subtitle: "\(home.batchLabel)，总有你没听过的。"
            )
            .padding(.horizontal, 20)

            LazyVStack(spacing: 10) {
                ForEach(Array(home.discover.enumerated()), id: \.element.id) { index, episode in
                    DiscoverRow(index: index + 1, episode: episode, onOpen: { selectedEpisode = episode }, onPlay: { play(episode) })
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.bottom, 26)
    }

    // MARK: 品牌雷达

    private func brandSection(_ home: HomePayload) -> some View {
        let activeID = selectedBrandID ?? home.radarFirst?.id ?? home.brands.first?.id
        let activeBrand = home.brands.first { $0.id == activeID }
        let detail = home.radarFirst?.id == activeID ? home.radarFirst : nil
        return VStack(alignment: .leading, spacing: 14) {
            SectionHeading(
                title: "品牌雷达",
                subtitle: "近 7 天播客里聊到的品牌，点一个看提及片段。",
                trailing: "全部品牌 →",
                action: { if let url = URL(string: "https://wav.pub/brands") { InAppBrowser.present(url) } }
            )
            .padding(.horizontal, 20)

            FlowLayout(spacing: 8, lineSpacing: 10) {
                ForEach(home.brands) { brand in
                    BrandBubble(
                        brand: brand,
                        isSelected: brand.id == activeID,
                        maxMentions: home.brands.map(\.mentions).max() ?? 1
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) { selectedBrandID = brand.id }
                    }
                }
            }
            .padding(.horizontal, 20)

            BrandDetailCard(
                brand: activeBrand,
                detail: detail,
                onOpenEpisode: { selectedEpisode = $0 },
                onPlayEpisode: { play($0) },
                onOpenBrand: { brand in
                    if let url = URL(string: "https://wav.pub\(brand.url)") { InAppBrowser.present(url) }
                }
            )
            .padding(.horizontal, 20)
        }
        .padding(.bottom, 26)
    }

    // MARK: 刚刚收录

    private func latestSection(_ home: HomePayload) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeading(title: "刚刚收录", subtitle: "最新收录的单集，按发布时间排。")
                .padding(.horizontal, 20)
            LazyVStack(spacing: 0) {
                ForEach(Array(home.latest.enumerated()), id: \.element.id) { index, episode in
                    LatestRow(episode: episode, isFirst: index == 0, onOpen: { selectedEpisode = episode }, onPlay: { play(episode) })
                    if index < home.latest.count - 1 {
                        Divider().overlay(Color.wpBorder).padding(.leading, 66)
                    }
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.bottom, 26)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "waveform").foregroundStyle(Color.wpPurple)
                Text("声湃 WavPub").font(.subheadline.weight(.bold)).foregroundStyle(Color.wpInk)
            }
            Text("一期一期听完中文播客，帮听众找到藏得深的好节目。")
                .font(.caption)
                .foregroundStyle(Color.wpMuted)
                .lineSpacing(3)
            FlowLayout(spacing: 8, lineSpacing: 8) {
                FooterLink(title: "帮助中心", url: "https://wav.pub/help")
                FooterLink(title: "用户协议", url: "https://wav.pub/legal/listener-terms-v1")
                FooterLink(title: "隐私保护协议", url: "https://wav.pub/legal/listener-privacy-v1")
                FooterLink(title: "版权条款", url: "https://wav.pub/copyright/podcast-license-v2")
            }
            Text("© 声湃 · 内容来自 wav.pub 公开页面与 RSS · 个人自用原型")
                .font(.caption2)
                .foregroundStyle(Color.wpFaint)
                .lineSpacing(2)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 36)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.wpPurpleLight.opacity(0.55))
    }

    private func play(_ episode: Episode) {
        coordinator.play(episode)
    }
}

// MARK: - Home components

private struct HeroEpisodeCard: View {
    let episode: Episode
    let greeting: String
    let onOpen: () -> Void
    let onPlay: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(greeting, systemImage: "headphones")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.wpPurple)
                    Spacer()
                    Text("编辑精选").font(.caption2.weight(.semibold)).foregroundStyle(Color.wpFaint)
                }
                HStack(alignment: .top, spacing: 13) {
                    CoverImage(urlString: episode.cover, initial: episode.initial, width: 360)
                        .frame(width: 92, height: 92)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(episode.showTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.wpPurple)
                            .lineLimit(1)
                        Text(episode.title)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(Color.wpInk)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text("\(episode.dateText) · \(episode.durationText)")
                            .font(.caption)
                            .foregroundStyle(Color.wpMuted)
                    }
                    Spacer(minLength: 0)
                }
                Text(episode.why)
                    .font(.footnote)
                    .foregroundStyle(Color.wpBody)
                    .lineSpacing(3)
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)

            HStack(spacing: 8) {
                if let category = episode.categoryName {
                    TagChip(text: category)
                }
                if !episode.platformLabel.isEmpty {
                    TagChip(text: episode.platformLabel, tint: .wpBody, background: Color.wpChip)
                }
                Spacer()
                Button(action: onPlay) {
                    Label("播放", systemImage: "play.fill")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 15)
                        .frame(height: 36)
                        .background(Color.wpPurple, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("播放 \(episode.title)")
            }
        }
        .wpCard(padding: 16)
    }
}

private struct DiscoverRow: View {
    let index: Int
    let episode: Episode
    let onOpen: () -> Void
    let onPlay: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            HStack(alignment: .top, spacing: 11) {
                Text(String(format: "%02d", index))
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.wpPurple.opacity(0.55))
                    .frame(width: 24, alignment: .leading)
                    .padding(.top, 3)
                CoverImage(urlString: episode.cover, initial: episode.initial, width: 220)
                    .frame(width: 62, height: 62)
                VStack(alignment: .leading, spacing: 4) {
                    Text(episode.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.wpInk)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text("\(episode.showTitle) · \(episode.dateText) · \(episode.durationText)")
                        .font(.caption2)
                        .foregroundStyle(Color.wpMuted)
                        .lineLimit(1)
                    Text(episode.why)
                        .font(.caption)
                        .foregroundStyle(Color.wpBody)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .lineSpacing(2)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)

            Spacer(minLength: 2)
            Button(action: onPlay) {
                Image(systemName: "play.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Color.wpPurple, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("播放 \(episode.title)")
        }
        .wpCard(padding: 12, radius: 18)
    }
}

private struct BrandBubble: View {
    let brand: Brand
    let isSelected: Bool
    let maxMentions: Int
    let action: () -> Void

    var body: some View {
        let weight = max(0.0, min(1.0, Double(brand.mentions) / Double(max(1, maxMentions))))
        Button(action: action) {
            Text(brand.name)
                .font(.system(size: 13 + weight * 9, weight: isSelected ? .heavy : .semibold, design: .rounded))
                .foregroundStyle(isSelected ? .white : Color.wpPurpleDeep)
                .padding(.horizontal, 12 + weight * 5)
                .padding(.vertical, 7 + weight * 3)
                .background(
                    Capsule().fill(isSelected ? Color.wpPurple : Color.wpPurpleLight)
                )
                .overlay(Capsule().strokeBorder(isSelected ? Color.clear : Color.wpPurple.opacity(0.13), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

private struct BrandDetailCard: View {
    let brand: Brand?
    let detail: BrandDetail?
    let onOpenEpisode: (Episode) -> Void
    let onPlayEpisode: (Episode) -> Void
    let onOpenBrand: (Brand) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let brand {
                HStack(alignment: .firstTextBaseline) {
                    Text(brand.name).font(.headline.weight(.heavy)).foregroundStyle(Color.wpInk)
                    Spacer()
                    Button("品牌页 →") { onOpenBrand(brand) }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.wpPurple)
                        .buttonStyle(.plain)
                }
                Text(detail?.sub ?? "近 7 天 · 自然提及 \(brand.mentions) 次 · 商业合作 \(brand.ads) 期 · 出现在 \(brand.episodes) 档节目")
                    .font(.caption)
                    .foregroundStyle(Color.wpMuted)
                    .lineSpacing(2)
                if let moments = detail?.moments, !moments.isEmpty {
                    ForEach(Array(moments.prefix(2))) { moment in
                        if let episode = moment.episode {
                            HStack(alignment: .top, spacing: 10) {
                                HStack(alignment: .top, spacing: 10) {
                                    CoverImage(urlString: episode.cover, initial: episode.initial, width: 120)
                                        .frame(width: 46, height: 46)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(episode.title)
                                            .font(.footnote.weight(.semibold))
                                            .foregroundStyle(Color.wpInk)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        Text("\(!moment.atText.isEmpty ? moment.atText + " · " : "")\(moment.text.isEmpty ? episode.showTitle : moment.text)")
                                            .font(.caption2)
                                            .foregroundStyle(Color.wpMuted)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                .contentShape(Rectangle())
                                .onTapGesture { onOpenEpisode(episode) }

                                Spacer(minLength: 2)
                                Button { onPlayEpisode(episode) } label: {
                                    Image(systemName: "play.fill")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 30, height: 30)
                                        .background(Color.wpPurple, in: Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("播放 \(episode.title)")
                            }
                        }
                    }
                } else {
                    Text("这个品牌还没有可展示的提及片段，点击“品牌页”查看它出现在哪几期。")
                        .font(.caption)
                        .foregroundStyle(Color.wpMuted)
                }
            }
        }
        .wpCard(padding: 15, radius: 18)
    }
}

private struct AdvCard: View {
    let episode: Episode
    let onOpen: () -> Void
    let onPlay: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                CoverImage(urlString: episode.cover, initial: episode.initial, width: 240)
                    .frame(width: 68, height: 68)
                VStack(alignment: .leading, spacing: 4) {
                    Text(episode.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.wpInk)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text("\(episode.showTitle) · \(episode.dateText) · \(episode.durationText)")
                        .font(.caption2)
                        .foregroundStyle(Color.wpMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            ForEach(Array(episode.facts.prefix(3).enumerated()), id: \.offset) { _, fact in
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.wpPurple.opacity(0.7))
                        .padding(.top, 1)
                    Text(fact.text)
                        .font(.caption)
                        .foregroundStyle(Color.wpBody)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            HStack {
                Button(action: onOpen) {
                    Text("查看画像").font(.footnote.weight(.semibold)).foregroundStyle(Color.wpPurple)
                }
                .buttonStyle(.plain)
                Spacer()
                Button(action: onPlay) {
                    Label("听这一期", systemImage: "play.fill")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 13)
                        .frame(height: 34)
                        .background(Color.wpPurple, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .wpCard(padding: 14, radius: 18)
        .contentShape(RoundedRectangle(cornerRadius: 18))
    }
}

private struct LatestRow: View {
    let episode: Episode
    let isFirst: Bool
    let onOpen: () -> Void
    let onPlay: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            HStack(alignment: .top, spacing: 11) {
                CoverImage(urlString: episode.cover, initial: episode.initial, width: 140)
                    .frame(width: 50, height: 50)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if isFirst {
                            Text("今")
                                .font(.caption2.weight(.heavy))
                                .foregroundStyle(.white)
                                .frame(width: 18, height: 18)
                                .background(Color.wpPurple, in: RoundedRectangle(cornerRadius: 5))
                        }
                        Text(episode.title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.wpInk)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    Text("\(episode.showTitle) · \(episode.dateText) · \(episode.durationText)")
                        .font(.caption2)
                        .foregroundStyle(Color.wpMuted)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)

            Spacer(minLength: 2)
            Button(action: onPlay) {
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.wpPurple)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("播放 \(episode.title)")
        }
        .padding(.vertical, 10)
    }
}

private struct FooterLink: View {
    let title: String
    let url: String

    var body: some View {
        Button {
            if let url = URL(string: url) { InAppBrowser.present(url) }
        } label: {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.wpBody)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.wpCard.opacity(0.85), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.wpBorder, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }
}
