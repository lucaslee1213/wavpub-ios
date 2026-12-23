import SwiftUI

private struct EpisodeShowDestination: Identifiable {
    let id: String
    let title: String
}

struct EpisodeDetailView: View {
    @EnvironmentObject private var coordinator: PlaybackCoordinator
    @EnvironmentObject private var account: WavPubAccountStore
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var metadataResolver: EpisodeMetadataResolver

    @State private var episode: Episode
    @State private var detail: EpisodeDetailPayload?
    @State private var isLoadingDetail = false
    @State private var detailError: String?
    @State private var showFullPlayer = false
    @State private var showDeleteDownload = false
    @State private var moreEpisode: Episode?
    @State private var showDestination: EpisodeShowDestination?
    @State private var isCheckingVTT = false
    @State private var vttCheckMessage: String?

    init(episode: Episode) {
        _episode = State(initialValue: episode)
    }

    // MARK: Derived data

    /// The episode enriched with full wav.pub detail + RSS metadata.
    private var displayEpisode: Episode {
        let resolved = metadataResolver.applyCachedMetadata(to: episode)
        guard let detail else { return resolved }
        var base = detail.episode
        if base.feedURL == nil || base.feedURL?.isEmpty == true {
            base.feedURL = detail.feedURL ?? detail.rssURL ?? resolved.feedURL
        }
        if base.transcriptURL == nil {
            base.transcriptURL = resolved.transcriptURL ?? episode.transcriptURL
            base.transcriptType = resolved.transcriptType ?? episode.transcriptType
            base.transcriptLanguage = resolved.transcriptLanguage ?? episode.transcriptLanguage
            base.chaptersURL = base.chaptersURL ?? resolved.chaptersURL ?? episode.chaptersURL
        }
        if base.rssGUID == nil { base.rssGUID = resolved.rssGUID ?? episode.rssGUID }
        if base.wavpubGUID == nil { base.wavpubGUID = resolved.wavpubGUID ?? episode.wavpubGUID }
        if base.podcastGUID == nil { base.podcastGUID = resolved.podcastGUID ?? episode.podcastGUID }
        if base.notesHTML == nil { base.notesHTML = resolved.notesHTML ?? episode.notesHTML }
        return base
    }

    private var feedURL: String? {
        displayEpisode.feedURL ?? detail?.feedURL ?? detail?.rssURL ?? episode.feedURL
    }

    private var notesBlocks: [NoteBlock] {
        if let detail, !detail.notes.isEmpty { return detail.notes }
        let html = episode.notesHTML ?? displayEpisode.notesHTML ?? ""
        return HTMLNoteParser.blocks(from: html)
    }

    private var listenState: ServerProgress? {
        account.listenState(for: displayEpisode)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    actionButtons
                    if !account.isLoggedIn {
                        accountHint
                    }
                    if let state = listenState, state.pos > 0 || state.finished {
                        progressCard(state)
                    }
                    transcriptHintCard
                    detailBody
                    disclaimer
                }
                .padding(20)
                .padding(.bottom, 28)
            }
            .background(Color.wpBackground)
            .navigationTitle("单集详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .task(id: episode.episodeID) {
                await loadDetailIfNeeded()
                await account.ensureProgress(for: [displayEpisode])
            }
            .fullScreenCover(isPresented: $showFullPlayer) {
                FullPlayerView()
            }
            .sheet(item: $moreEpisode) { item in
                EpisodeDetailView(episode: item)
            }
            .sheet(item: $showDestination) { destination in
                PodcastDetailView(showID: destination.id, fallbackTitle: destination.title)
            }
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: .wavpubDebugPlayDetail)) { _ in
                coordinator.play(displayEpisode, openPlayer: false)
                showFullPlayer = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .wavpubDebugOpenShow)) { _ in
                openShow()
            }
            #endif
            .confirmationDialog("删除本地缓存？", isPresented: $showDeleteDownload, titleVisibility: .visible) {
                Button("删除缓存音频", role: .destructive) {
                    downloads.delete(episodeID: displayEpisode.cacheKey)
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只删除已下载到本机的音频；逐字稿会保留。")
            }
        }
    }

    @Environment(\.dismiss) private var dismiss

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                CoverImage(urlString: displayEpisode.cover, initial: displayEpisode.initial, width: 420, cornerRadius: 18)
                    .frame(width: 104, height: 104)
                VStack(alignment: .leading, spacing: 5) {
                    Button(action: openShow) {
                        HStack(spacing: 4) {
                            Text(displayEpisode.showTitle)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.wpPurple)
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Color.wpPurple.opacity(0.65))
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看节目：\(displayEpisode.showTitle)")
                    Text(displayEpisode.title)
                        .font(.title3.weight(.heavy))
                        .foregroundStyle(Color.wpInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(displayEpisode.dateText) · \(displayEpisode.durationText)")
                        .font(.caption)
                        .foregroundStyle(Color.wpMuted)
                    if let category = displayEpisode.categoryName {
                        TagChip(text: category)
                            .padding(.top, 2)
                    }
                }
            }
            FlowLayout(spacing: 7, lineSpacing: 7) {
                if displayEpisode.hasRSSVTT {
                    TagChip(text: "VTT 可用", tint: Color.wpSuccess, background: Color.wpSuccessBg)
                } else if displayEpisode.transcriptURL == "", displayEpisode.officialTranscriptURL == nil {
                    TagChip(text: "无 VTT · 本机转写", tint: .wpPurple, background: .wpPurpleLight)
                } else {
                    TagChip(text: "VTT 可预检", tint: .wpPurple, background: .wpPurpleLight)
                }
                if let state = listenState, state.finished {
                    TagChip(text: "已听完", tint: Color.wpSuccess, background: Color.wpSuccessBg)
                } else if let state = listenState, state.pos > 0 {
                    TagChip(text: "已听 \(Int(state.fraction * 100))%", tint: Color.wpWarning, background: Color.wpWarnBg)
                }
                if downloads.localURL(for: displayEpisode.cacheKey) != nil {
                    TagChip(text: "已缓存", tint: .wpPurple, background: .wpPurpleLight)
                }
            }
        }
    }

    // MARK: Actions

    private var playButtonTitle: String {
        if let resume = account.resumePosition(for: displayEpisode) {
            return "继续播放 · \(TimeFormat.clock(resume))"
        }
        if let state = listenState, state.finished { return "重新播放" }
        return "播放这一期"
    }

    private var actionButtons: some View {
        VStack(spacing: 10) {
            Button {
                coordinator.play(displayEpisode, openPlayer: false)
                showFullPlayer = true
            } label: {
                Label(playButtonTitle, systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(PillButtonStyle(filled: true))

            HStack(spacing: 10) {
                if account.isLoggedIn, displayEpisode.syncID != nil {
                    Button {
                        Task { await account.addToQueue(displayEpisode) }
                    } label: {
                        Label(account.isInQueue(displayEpisode) ? "已加入待播" : "加入待播", systemImage: account.isInQueue(displayEpisode) ? "text.badge.checkmark" : "text.badge.plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PillButtonStyle(filled: false))
                    .disabled(account.isInQueue(displayEpisode))
                    .opacity(account.isInQueue(displayEpisode) ? 0.6 : 1)
                }
                Button {
                    handleDownloadTap()
                } label: {
                    downloadButtonLabel
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(filled: false))
            }
        }
    }

    @ViewBuilder
    private var downloadButtonLabel: some View {
        switch downloads.phase(for: displayEpisode.cacheKey) {
        case .completed:
            Label("已缓存本机", systemImage: "checkmark.circle.fill")
        case .downloading:
            let progress = downloads.activeState(for: displayEpisode.cacheKey)?.progress ?? 0
            Label(progress > 0 ? "缓存中 \(Int(progress * 100))%" : "缓存中…", systemImage: "stop.circle")
        case .failed:
            Label("重试缓存", systemImage: "arrow.clockwise.circle")
        default:
            Label("缓存到本机", systemImage: "arrow.down.circle")
        }
    }

    private func handleDownloadTap() {
        switch downloads.phase(for: displayEpisode.cacheKey) {
        case .notDownloaded:
            downloads.startDownload(episode: displayEpisode)
        case .downloading:
            downloads.cancelDownload(episodeID: displayEpisode.cacheKey)
        case .completed:
            showDeleteDownload = true
        case .failed:
            downloads.clearFailure(for: displayEpisode.cacheKey)
            downloads.startDownload(episode: displayEpisode)
        case .paused:
            downloads.startDownload(episode: displayEpisode)
        }
    }

    private var accountHint: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "person.crop.circle.badge.checkmark").foregroundStyle(Color.wpPurple)
            VStack(alignment: .leading, spacing: 2) {
                Text("登录后同步进度与状态").font(.footnote.weight(.semibold)).foregroundStyle(Color.wpInk)
                Text("跨设备同步进度、已听完状态和待播；不登录也能播放和读取 VTT。")
                    .font(.caption).foregroundStyle(Color.wpMuted).lineSpacing(2)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.wpPurpleLight, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func progressCard(_ state: ServerProgress) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(state.finished ? "已听完" : "账号同步进度", systemImage: state.finished ? "checkmark.seal.fill" : "chart.bar.fill")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(state.finished ? Color.wpSuccess : Color.wpPurple)
                Spacer()
                if !state.finished {
                    Text("\(Int(state.fraction * 100))%")
                        .font(.footnote.weight(.bold).monospacedDigit())
                        .foregroundStyle(Color.wpPurple)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.wpPurpleLight)
                    Capsule().fill(Color.wpPurple).frame(width: max(6, geo.size.width * max(state.finished ? 1 : state.fraction, state.finished ? 1 : 0.02)))
                }
            }
            .frame(height: 7)
            HStack {
                if state.finished {
                    Text("已听完，状态已同步。")
                } else {
                    Text("上次听到 \(TimeFormat.clock(state.pos))，播放自动续播。")
                }
                Spacer()
            }
            .font(.caption)
            .foregroundStyle(Color.wpMuted)
            if let notice = account.syncNotice, !notice.isEmpty {
                Text(notice).font(.caption2).foregroundStyle(Color.wpWarning)
            }
        }
        .wpCard(padding: 14, radius: 16)
    }

    // MARK: Transcript hint

    private var transcriptHintCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "captions.bubble.fill").foregroundStyle(Color.wpPurple)
                VStack(alignment: .leading, spacing: 4) {
                    Text(transcriptTitle).font(.footnote.weight(.bold)).foregroundStyle(Color.wpInk)
                    Text(transcriptBody).font(.caption).foregroundStyle(Color.wpMuted).lineSpacing(3)
                    if let vttCheckMessage {
                        Text(vttCheckMessage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.wpPurpleDeep)
                            .padding(.top, 2)
                    }
                }
            }
            if !displayEpisode.hasRSSVTT, !isCheckingVTT {
                Button {
                    checkRSSForVTT()
                } label: {
                    Label("预检逐字稿", systemImage: "checkmark.shield")
                        .font(.caption.weight(.bold))
                }
                .buttonStyle(PillButtonStyle(filled: false))
            } else if isCheckingVTT {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.75)
                    Text("正在检查 VTT…").font(.caption).foregroundStyle(Color.wpMuted)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.wpPurpleLight, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var transcriptTitle: String {
        if displayEpisode.hasRSSVTT { return "VTT 逐字稿可用" }
        if displayEpisode.transcriptURL == "", displayEpisode.officialTranscriptURL == nil { return "暂无 VTT" }
        return "可预检官方 VTT"
    }

    private var transcriptBody: String {
        if displayEpisode.hasRSSVTT {
            return "播放时自动读取 RSS 中的 VTT。"
        }
        if displayEpisode.transcriptURL == "", displayEpisode.officialTranscriptURL == nil {
            return "播放后可由本机边听边转写（模拟器不支持，请用真机）。"
        }
        return "播放时自动检查声湃官方 VTT：有 VTT 就用，没有就本机转写。"
    }

    private func checkRSSForVTT() {
        guard !isCheckingVTT else { return }
        isCheckingVTT = true
        vttCheckMessage = nil
        let target = displayEpisode
        Task {
            let result = await metadataResolver.resolveTranscript(for: target)
            isCheckingVTT = false
            if result.vttAvailable {
                episode = mergedEpisode(base: episode, resolved: result.episode)
                vttCheckMessage = "找到了 VTT，播放后会自动读取"
            } else if result.feedFetched {
                episode = mergedEpisode(base: episode, resolved: result.episode)
                vttCheckMessage = "没有找到 VTT，播放后将由本机边听边转写"
            } else {
                vttCheckMessage = "暂时读不到逐字稿：\(result.errorMessage ?? "网络或源站限制")；播放后仍会尝试本机转写"
            }
        }
    }

    // MARK: Detail body

    @ViewBuilder
    private var detailBody: some View {
        if isLoadingDetail, detail == nil {
            HStack(spacing: 10) {
                ProgressView()
                Text("加载完整详情…").font(.footnote).foregroundStyle(Color.wpMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .wpCard(padding: 16)
        }
        if let detailError, detail == nil {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.wpWarning)
                VStack(alignment: .leading, spacing: 6) {
                    Text("详情加载失败").font(.footnote.weight(.bold)).foregroundStyle(Color.wpInk)
                    Text(detailError).font(.caption).foregroundStyle(Color.wpMuted)
                    Text("请检查网络后重试。")
                        .font(.caption2).foregroundStyle(Color.wpFaint)
                    Button("重试") { Task { await loadDetailIfNeeded(force: true) } }
                        .buttonStyle(PillButtonStyle(filled: false))
                }
            }
            .wpCard(padding: 14, radius: 16)
        }

        if let detail {
            if !detail.highlights.isEmpty {
                sectionCard(title: "本期看点", icon: "sparkles") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(detail.highlights) { highlight in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(highlight.label)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color.wpPurple)
                                Text(highlight.text)
                                    .font(.subheadline)
                                    .foregroundStyle(Color.wpBody)
                                    .lineSpacing(3)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.wpPurpleLight.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
            }

            if let summary = detail.summary, !summary.isEmpty {
                sectionCard(title: "本期概要", icon: "doc.text") {
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(Color.wpBody)
                        .lineSpacing(4)
                }
            }

            if !detail.chapters.isEmpty {
                sectionCard(title: "章节 · \(detail.chapters.count) 段", icon: "list.bullet.indent") {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(detail.chapters) { chapter in
                            HStack(alignment: .top, spacing: 11) {
                                Button {
                                    play(from: chapter.at)
                                } label: {
                                    Label(chapter.atText.isEmpty ? TimeFormat.clock(chapter.at) : chapter.atText, systemImage: "play.fill")
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(Color.wpPurple)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(Color.wpPurpleLight, in: Capsule())
                                }
                                .buttonStyle(.plain)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(chapter.title)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(Color.wpInk)
                                        .multilineTextAlignment(.leading)
                                    if !chapter.summary.isEmpty {
                                        Text(chapter.summary)
                                            .font(.caption)
                                            .foregroundStyle(Color.wpBody)
                                            .lineSpacing(3)
                                            .multilineTextAlignment(.leading)
                                    }
                                    if chapter.end > chapter.at {
                                        Text("\(TimeFormat.clock(chapter.at)) – \(TimeFormat.clock(chapter.end))")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(Color.wpFaint)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
            }

            if !detail.mentions.isEmpty {
                sectionCard(title: "本期提及 · \(detail.mentions.count)", icon: "number") {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(detail.mentions) { mention in
                            HStack(alignment: .top, spacing: 10) {
                                Button {
                                    play(from: mention.at)
                                } label: {
                                    Text(mention.atText.isEmpty ? TimeFormat.clock(mention.at) : mention.atText)
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(Color.wpPurple)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.wpPurpleLight, in: Capsule())
                                }
                                .buttonStyle(.plain)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(mention.name).font(.footnote.weight(.bold)).foregroundStyle(Color.wpInk)
                                        if !mention.word.isEmpty {
                                            Text(mention.word)
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(sentimentColor(mention.sentiment))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(sentimentColor(mention.sentiment).opacity(0.12), in: Capsule())
                                        }
                                    }
                                    if !mention.note.isEmpty {
                                        Text(mention.note)
                                            .font(.caption)
                                            .foregroundStyle(Color.wpBody)
                                            .lineSpacing(2)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
            }

            if detail.audience != nil || detail.school != nil {
                sectionCard(title: "听众与风格", icon: "person.2") {
                    VStack(alignment: .leading, spacing: 9) {
                        if let audience = detail.audience {
                            infoLine("听众", audience.line)
                            if !audience.who.isEmpty { infoLine("更适合", audience.who) }
                        }
                        if let school = detail.school {
                            infoLine("风格", school.label + (school.note.isEmpty ? "" : "：\(school.note)"))
                        }
                        ForEach(Array(displayEpisode.facts.dropFirst(3).enumerated()), id: \.offset) { _, fact in
                            infoLine("画像", fact.text)
                        }
                    }
                }
            }
        } else if !displayEpisode.why.isEmpty {
            sectionCard(title: "本期概要", icon: "doc.text") {
                Text(displayEpisode.why)
                    .font(.subheadline)
                    .foregroundStyle(Color.wpBody)
                    .lineSpacing(4)
            }
        }

        if !displayEpisode.facts.isEmpty, detail == nil {
            sectionCard(title: "这一期的画像", icon: "chart.bar.doc.horizontal") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(displayEpisode.facts.enumerated()), id: \.offset) { _, fact in
                        HStack(alignment: .top, spacing: 8) {
                            Circle().fill(Color.wpPurple.opacity(0.7)).frame(width: 5, height: 5).padding(.top, 6)
                            Text(fact.text).font(.footnote).foregroundStyle(Color.wpBody).lineSpacing(2)
                        }
                    }
                }
            }
        }

        if !notesBlocks.isEmpty {
            sectionCard(title: "节目说明", icon: "text.alignleft") {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(notesBlocks) { block in
                        NoteBlockView(block: block)
                    }
                }
            }
        }

        whereToListenCard

        if let detail, !detail.more.isEmpty {
            sectionCard(title: "\(displayEpisode.showTitle) · 更多单集", icon: "rectangle.stack") {
                VStack(spacing: 0) {
                    ForEach(Array(detail.more.enumerated()), id: \.element.id) { index, item in
                        HStack(alignment: .top, spacing: 10) {
                            HStack(alignment: .top, spacing: 10) {
                                CoverImage(urlString: item.cover, initial: item.initial, width: 140, cornerRadius: 10)
                                    .frame(width: 50, height: 50)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title).font(.footnote.weight(.semibold)).foregroundStyle(Color.wpInk).lineLimit(2).multilineTextAlignment(.leading)
                                    Text("\(item.dateText) · \(item.durationText)").font(.caption2).foregroundStyle(Color.wpMuted)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { moreEpisode = item }

                            Spacer(minLength: 2)
                            Button {
                                coordinator.play(item, openPlayer: false)
                                showFullPlayer = true
                            } label: {
                                Image(systemName: "play.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 30, height: 30)
                                    .background(Color.wpPurple, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("播放 \(item.title)")
                        }
                        .padding(.vertical, 8)
                        if index < detail.more.count - 1 {
                            Divider().overlay(Color.wpBorder).padding(.leading, 60)
                        }
                    }
                }
            }
        }
    }

    private var whereToListenCard: some View {
        sectionCard(title: "收听与来源", icon: "antenna.radiowaves.left.and.right") {
            VStack(alignment: .leading, spacing: 10) {
                if !displayEpisode.platformLabel.isEmpty, let url = URL(string: displayEpisode.platformURL) {
                    Button {
                        InAppBrowser.present(url)
                    } label: {
                        Label("原平台：\(displayEpisode.platformLabel)", systemImage: "arrow.up.right.square")
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.wpPurple)
                }
                if let feed = feedURL, !feed.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("RSS 地址（VTT 也从这里读取）").font(.caption.weight(.semibold)).foregroundStyle(Color.wpMuted)
                        Text(feed).font(.caption2.monospaced()).foregroundStyle(Color.wpBody).textSelection(.enabled)
                    }
                }
                if let pageURL = episode.pageURL ?? displayEpisode.pageURL {
                    Button {
                        InAppBrowser.present(pageURL)
                    } label: {
                        Label("在 wav.pub 查看", systemImage: "safari")
                            .font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.wpPurple)
                }
                if let blurb = detail?.podcast?.blurb, !blurb.isEmpty {
                    Text("关于《\(displayEpisode.showTitle)》：\(blurb)")
                        .font(.caption)
                        .foregroundStyle(Color.wpMuted)
                        .lineSpacing(3)
                }
            }
        }
    }

    private func infoLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.wpPurple)
                .frame(width: 48, alignment: .leading)
            Text(value)
                .font(.footnote)
                .foregroundStyle(Color.wpBody)
                .lineSpacing(2)
        }
    }

    private func sentimentColor(_ sentiment: String) -> Color {
        switch sentiment.lowercased() {
        case "pos", "positive": return Color.wpSuccess
        case "neg", "negative": return Color.wpDanger
        default: return Color.wpMuted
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

    private var disclaimer: some View {
        Text("概要、看点、章节、画像与提及由声湃 AI 或创作者生成，可能有误；内容版权归创作者所有。本机逐字稿仅保存在此设备。")
            .font(.caption2)
            .foregroundStyle(Color.wpFaint)
            .lineSpacing(2)
    }

    // MARK: Actions

    private func play(from startAt: Double) {
        coordinator.play(displayEpisode, startAt: startAt, openPlayer: false)
        showFullPlayer = true
    }

    private func openShow() {
        let current = displayEpisode
        // wav.pub show pages carry a "/p/<pub_id>" path.
        if let range = current.showPath.range(of: "/p/") {
            let id = String(current.showPath[range.upperBound...]).split(separator: "/").first.map(String.init) ?? ""
            if !id.isEmpty {
                showDestination = EpisodeShowDestination(id: id, title: current.showTitle)
                return
            }
        }
        // Episodes from the home/BFF detail usually expose a WavPub pub id in showID.
        let looksLikePubID = !current.showID.isEmpty && current.showID != current.showTitle && !current.showID.contains(" ")
        if looksLikePubID {
            showDestination = EpisodeShowDestination(id: current.showID, title: current.showTitle)
            return
        }
        // Last resort: in-app Safari on the original episode/show link.
        if let path = URL(string: current.showPath), let scheme = path.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            InAppBrowser.present(path)
        }
    }

    private func mergedEpisode(base: Episode, resolved: Episode) -> Episode {
        var result = base
        result.feedURL = resolved.feedURL ?? base.feedURL
        if resolved.transcriptURL != nil {
            result.transcriptURL = resolved.transcriptURL
            result.transcriptType = resolved.transcriptType ?? base.transcriptType
            result.transcriptLanguage = resolved.transcriptLanguage ?? base.transcriptLanguage
            result.chaptersURL = resolved.chaptersURL ?? base.chaptersURL
        }
        result.rssGUID = resolved.rssGUID ?? base.rssGUID
        result.wavpubGUID = resolved.wavpubGUID ?? base.wavpubGUID
        result.podcastGUID = resolved.podcastGUID ?? base.podcastGUID
        return result
    }

    private func loadDetailIfNeeded(force: Bool = false) async {
        guard !episode.episodeID.isEmpty else { return }
        if !force, detail != nil { return }
        isLoadingDetail = true
        detailError = nil
        defer { isLoadingDetail = false }
        do {
            let payload = try await metadataResolver.fetchDetail(episodeID: episode.episodeID, force: force)
            detail = payload
        } catch {
            detailError = "无法加载这一期的完整详情：\(FeedStore.friendlyMessage(error))"
        }
    }

}

// MARK: - Note block rendering

struct NoteBlockView: View {
    let block: NoteBlock

    var body: some View {
        switch block.kind {
        case "heading":
            Text(block.text)
                .font(block.level == 2 ? .headline.weight(.heavy) : .subheadline.weight(.bold))
                .foregroundStyle(Color.wpInk)
                .padding(.top, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
        case "listItem":
            HStack(alignment: .top, spacing: 8) {
                Text("•").font(.subheadline.weight(.bold)).foregroundStyle(Color.wpPurple).frame(width: 10)
                Text(block.text).font(.subheadline).foregroundStyle(Color.wpBody).lineSpacing(3)
            }
        case "quote":
            Text(block.text)
                .font(.subheadline)
                .italic()
                .foregroundStyle(Color.wpBody)
                .lineSpacing(3)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.wpPurple.opacity(0.5)).frame(width: 3)
                }
        default:
            Text(block.text)
                .font(.subheadline)
                .foregroundStyle(Color.wpBody)
                .lineSpacing(4)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
