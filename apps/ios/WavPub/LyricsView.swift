import SwiftUI

struct LyricsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var player: PlayerModel
    @EnvironmentObject private var clock: PlaybackClock
    @EnvironmentObject private var transcripts: TranscriptStore
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var settings: SettingsStore
    @ObservedObject var backdrop: CoverBackdropModel

    @State private var isFollowing = true

    private var lines: [TranscriptLine] { transcripts.lines }

    private var activeIndex: Int {
        let lines = lines
        guard !lines.isEmpty else { return -1 }
        let time = clock.currentTime + 0.12
        guard let first = lines.first, time >= first.start else { return -1 }
        // Lines are sorted by start time: binary search instead of an O(n) scan
        // that used to run once per visible row.
        var low = 0
        var high = lines.count - 1
        var answer = -1
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].start <= time {
                answer = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return answer
    }

    private var activeLineID: String? {
        guard activeIndex >= 0, activeIndex < lines.count else { return nil }
        return lines[activeIndex].id
    }

    var body: some View {
        ZStack {
            PlayerBackdrop(episode: player.currentEpisode, coverImage: backdrop.image)
            VStack(spacing: 0) {
                header
                lyricsScroll
                footerControls
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            isFollowing = true
            backdrop.load(cover: player.currentEpisode?.cover)
            if let episode = player.currentEpisode, transcripts.episodeID != episode.cacheKey {
                transcripts.handleEpisodeStarted(episode, localURL: downloads.localURL(for: episode.cacheKey))
            }
        }
        .onChange(of: player.currentEpisode?.cover) { _, cover in
            backdrop.load(cover: cover)
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 10) {
            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                        .lyricCircleControl()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("收起逐字稿")
                Spacer()
                statusPill
            }
            VStack(spacing: 3) {
                Text(player.currentEpisode?.title ?? "逐字稿")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white.opacity(0.94))
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.30), radius: 5, x: 0, y: 2)
                Text(player.currentEpisode?.showTitle ?? "")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.24), radius: 4, x: 0, y: 2)
            }
            .padding(.horizontal, 18)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    private var statusPill: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusColor)
                .frame(width: 6, height: 6)
            Text(statusLabel)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white.opacity(0.92))
        }
        .padding(.horizontal, 11)
        .frame(height: 34)
        .lyricCapsuleControl()
        .accessibilityLabel("逐字稿状态：\(statusLabel)")
    }

    private var statusLabel: String {
        guard transcripts.episodeID == player.currentEpisode?.cacheKey else { return "准备中" }
        switch transcripts.status {
        case .loading: return "读取 RSS"
        case .ready: return transcripts.source == .vtt ? "VTT 逐字稿" : "本机逐字稿"
        case .transcribing: return "本机转写中"
        case .needsLocal: return "等待生成"
        case .failed: return "转写失败"
        case .none: return "准备中"
        }
    }

    private var statusColor: Color {
        guard transcripts.episodeID == player.currentEpisode?.cacheKey else { return .white.opacity(0.6) }
        switch transcripts.status {
        case .ready: return transcripts.source == .vtt ? Color(hex: "#6fd3a0") : Color(hex: "#ffd39a")
        case .transcribing, .loading: return Color(hex: "#b8a9ff")
        case .failed: return Color(hex: "#ff8a8a")
        default: return .white.opacity(0.6)
        }
    }

    // MARK: Lyrics scroll

    private var lyricsScroll: some View {
        let active = activeIndex
        return ScrollViewReader { proxy in
            ZStack(alignment: .bottom) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 22) {
                        if lines.isEmpty {
                            emptyState
                                .frame(maxWidth: .infinity)
                                .padding(.top, 42)
                                .padding(.bottom, 80)
                        } else {
                            Color.clear.frame(height: 24)
                            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                                LyricLineRow(line: line, state: rowState(for: index, active: active))
                                    .id(line.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture { tapLine(line, proxy: proxy) }
                            }
                            if let volatile = transcripts.volatileText, !volatile.isEmpty {
                                volatileRow(volatile)
                            }
                            if transcripts.status == .transcribing {
                                transcribingTail
                            }
                            partialTail
                            Color.clear.frame(height: 150)
                        }
                    }
                    .padding(.horizontal, 26)
                }
                .scrollIndicators(.hidden)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 8).onChanged { _ in
                        if isFollowing { isFollowing = false }
                    }
                )
                .onChange(of: activeLineID) { _, newValue in
                    guard isFollowing else { return }
                    scroll(proxy: proxy, to: newValue, animated: true)
                }
                .onChange(of: lines.count) { _, _ in
                    guard isFollowing else { return }
                    scroll(proxy: proxy, to: activeLineID, animated: false)
                }
                .onChange(of: player.isPlaying) { _, playing in
                    if playing, isFollowing { scroll(proxy: proxy, to: activeLineID, animated: true) }
                }

                if !isFollowing, !lines.isEmpty {
                    Button {
                        isFollowing = true
                        scroll(proxy: proxy, to: activeLineID, animated: true)
                    } label: {
                        Label("回到正在播放", systemImage: "arrow.down")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 15)
                            .frame(height: 38)
                            .lyricCapsuleControl()
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.22), value: isFollowing)
        }
    }

    private func rowState(for index: Int, active: Int) -> LyricLineState {
        if active < 0 { return .upcoming }
        if index < active { return .past }
        if index == active { return .active }
        return .upcoming
    }

    private func scroll(proxy: ScrollViewProxy, to id: String?, animated: Bool) {
        guard let id else { return }
        if animated {
            withAnimation(.easeInOut(duration: 0.5)) {
                proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.33))
            }
        } else {
            proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.33))
        }
    }

    private func tapLine(_ line: TranscriptLine, proxy: ScrollViewProxy) {
        player.seek(to: line.start)
        isFollowing = true
        withAnimation(.easeInOut(duration: 0.35)) {
            proxy.scrollTo(line.id, anchor: UnitPoint(x: 0.5, y: 0.33))
        }
    }

    private func volatileRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "waveform")
                .font(.caption)
                .foregroundStyle(Color(hex: "#b8a9ff"))
                .padding(.top, 8)
            Text(text)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
                .lineSpacing(6)
                .blur(radius: 0.4)
        }
        .transition(.opacity)
    }

    private var transcribingTail: some View {
        HStack(spacing: 8) {
            ProgressView().tint(.white.opacity(0.7)).scaleEffect(0.8)
            Text("继续听写中 · 已到 \(TimeFormat.clock(transcripts.coveredUntil))")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
        }
        .padding(.top, 6)
    }

    @ViewBuilder
    private var partialTail: some View {
        if transcripts.status == .needsLocal || transcripts.status == .failed {
            VStack(alignment: .leading, spacing: 8) {
                if transcripts.status == .failed, !transcripts.statusMessage.isEmpty {
                    Text(transcripts.statusMessage)
                        .font(.caption)
                        .foregroundStyle(Color(hex: "#ffd39a"))
                        .lineSpacing(2)
                }
                Button {
                    transcripts.requestLocalTranscription()
                } label: {
                    Label(transcripts.status == .failed ? "重试本机转写" : "继续生成逐字稿 · 从 \(TimeFormat.clock(transcripts.coveredUntil)) 开始", systemImage: "waveform.badge.mic")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 15)
                        .frame(height: 40)
                        .lyricCapsuleControl()
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 8)
        }
    }

    // MARK: Empty / states

    @ViewBuilder
    private var emptyState: some View {
        if transcripts.episodeID != player.currentEpisode?.cacheKey {
            VStack(spacing: 14) {
                ProgressView().tint(.white)
                Text("正在准备逐字稿…").font(.subheadline).foregroundStyle(.white.opacity(0.7))
            }
        } else {
            switch transcripts.status {
            case .none, .loading:
                VStack(spacing: 14) {
                    ProgressView().tint(.white)
                    Text(transcripts.statusMessage.isEmpty ? "正在读取逐字稿…" : transcripts.statusMessage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.8))
                }
            case .needsLocal:
                VStack(spacing: 14) {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                    Text("这期还没有逐字稿").font(.title3.weight(.heavy)).foregroundStyle(.white)
                    Text(transcripts.statusMessage.isEmpty ? "这期没有可用 VTT，可本机边听边转写。" : transcripts.statusMessage)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.66))
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                    Button {
                        transcripts.requestLocalTranscription()
                    } label: {
                        Label("开始本机逐字稿", systemImage: "waveform.badge.mic")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color(hex: "#1b1735"))
                            .padding(.horizontal, 20)
                            .frame(height: 46)
                            .background(.white, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                    Text("使用系统语音模型，音频与文字不出设备；首次会下载中文语音资源。")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.5))
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .padding(.horizontal, 12)
                }
            case .transcribing:
                VStack(spacing: 14) {
                    if let active = downloads.activeState(for: player.currentEpisode?.cacheKey ?? ""), active.phase == .downloading {
                        Text("先把这一期缓存到本机").font(.headline.weight(.bold)).foregroundStyle(.white)
                        ProgressView(value: active.progress)
                            .tint(.white)
                            .frame(maxWidth: 240)
                        Text("\(Int(active.progress * 100))% · 缓存完成后自动听写")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.65))
                    } else {
                        ProgressView().tint(.white)
                        Text("正在边听边生成逐字稿").font(.headline.weight(.bold)).foregroundStyle(.white)
                        Text(transcripts.statusMessage.isEmpty ? "正在启动本机语音模型…" : transcripts.statusMessage)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.68))
                            .multilineTextAlignment(.center)
                    }
                    Text("首批文字通常十几秒出现；后台可能暂停，回到前台自动继续。")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.5))
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .padding(.horizontal, 12)
                }
            case .failed:
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(Color(hex: "#ffd39a"))
                    Text("本机逐字稿没有完成").font(.title3.weight(.heavy)).foregroundStyle(.white)
                    Text(transcripts.statusMessage.isEmpty ? "本机转写失败，请重试。" : transcripts.statusMessage)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.68))
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                    Button {
                        transcripts.requestLocalTranscription()
                    } label: {
                        Label("重试本机转写", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color(hex: "#1b1735"))
                            .padding(.horizontal, 20)
                            .frame(height: 46)
                            .background(.white, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            case .ready:
                VStack(spacing: 12) {
                    Image(systemName: "text.quote").font(.system(size: 30)).foregroundStyle(.white.opacity(0.7))
                    Text("逐字稿为空").font(.headline).foregroundStyle(.white)
                    Text(transcripts.statusMessage).font(.subheadline).foregroundStyle(.white.opacity(0.65))
                }
            }
        }
    }

    // MARK: Footer transport

    private var footerControls: some View {
        VStack(spacing: 6) {
            HStack(spacing: 34) {
                Button {
                    player.skipBackward()
                    isFollowing = true
                } label: {
                    SkipGlyph(direction: .backward, seconds: settings.skipBackward, size: 27)
                        .frame(width: 48, height: 48)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("后退 \(settings.skipBackward) 秒")

                Button {
                    player.togglePlayPause()
                } label: {
                    ZStack {
                        Circle().fill(.white)
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(Color(hex: "#1b1735"))
                            .offset(x: player.isPlaying ? 0 : 1.5)
                    }
                    .frame(width: 58, height: 58)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? "暂停" : "播放")

                Button {
                    player.skipForward()
                    isFollowing = true
                } label: {
                    SkipGlyph(direction: .forward, seconds: settings.skipForward, size: 27)
                        .frame(width: 48, height: 48)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("快进 \(settings.skipForward) 秒")
            }
            .padding(.top, 8)
            HStack(spacing: 6) {
                Text(TimeFormat.clock(clock.currentTime))
                Text("·")
                Text("快退 \(settings.skipBackward)s / 快进 \(settings.skipForward)s")
                Text("·")
                Text(player.isPlaying ? "播放中" : "已暂停")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.white.opacity(0.5))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }
}

enum LyricLineState {
    case past
    case active
    case upcoming
}

private struct LyricLineRow: View {
    let line: TranscriptLine
    let state: LyricLineState

    var body: some View {
        Text(line.text)
            .font(.system(size: state == .active ? 26 : 23, weight: state == .active ? .heavy : .bold, design: .rounded))
            .foregroundStyle(color)
            .lineSpacing(6)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .scaleEffect(state == .active ? 1.0 : 0.985, anchor: .leading)
            .shadow(color: .black.opacity(state == .active ? 0.34 : 0.18), radius: 8, x: 0, y: 2)
            .animation(.easeInOut(duration: 0.28), value: state)
            .accessibilityLabel(line.text)
            .accessibilityValue(state == .active ? "正在播放" : (state == .past ? "已播放" : ""))
    }

    private var color: Color {
        switch state {
        case .active: return .white
        case .past: return .white.opacity(0.3)
        case .upcoming: return .white.opacity(0.56)
        }
    }
}


// MARK: - Unified control surfaces for the lyric screen

/// Frosted, theme-aware controls instead of bright glass tints, so button
/// surfaces stay in the same dark purple family as the lyric backdrop and text.
private extension View {
    func lyricCircleControl() -> some View {
        self
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.20), radius: 8, x: 0, y: 5)
    }

    func lyricCapsuleControl() -> some View {
        self
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.20), radius: 8, x: 0, y: 5)
    }
}
