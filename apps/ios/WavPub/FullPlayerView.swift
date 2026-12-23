import SwiftUI

struct FullPlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var player: PlayerModel
    @EnvironmentObject private var clock: PlaybackClock
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var transcripts: TranscriptStore
    @EnvironmentObject private var appModel: AppModel

    @State private var showLyrics = false
    @State private var dragValue: Double?
    @State private var showDeleteDownload = false
    @State private var showSpeedPicker = false
    @StateObject private var backdrop = CoverBackdropModel()

    var body: some View {
        GeometryReader { geo in
            let artSize = min(geo.size.width - 88, geo.size.height * 0.37)
            ZStack(alignment: .top) {
                PlayerBackdrop(episode: player.currentEpisode, coverImage: backdrop.image)
                if let episode = player.currentEpisode {
                    VStack(spacing: 0) {
                        topBar
                        artwork(episode: episode, size: artSize)
                            .padding(.top, 8)
                        meta(episode: episode)
                            .padding(.top, 12)
                        transcriptPanel
                            .padding(.top, 10)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        progressArea
                            .padding(.top, 2)
                        transport
                            .padding(.top, 6)
                        bottomRow(episode: episode)
                            .padding(.top, 8)
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 10)
                } else {
                    VStack(spacing: 16) {
                        Image(systemName: "waveform").font(.system(size: 40)).foregroundStyle(.white.opacity(0.6))
                        Text("还没有正在播放的单集").foregroundStyle(.white.opacity(0.8))
                        Button("关闭") { dismiss() }.buttonStyle(PillButtonStyle(filled: true, tint: .white))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .task(id: player.currentEpisode?.cover) {
            backdrop.load(cover: player.currentEpisode?.cover)
        }
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $showLyrics) {
            LyricsView(backdrop: backdrop)
        }
        .sheet(isPresented: $showSpeedPicker) {
            speedPickerSheet
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .wavpubDebugSpeedPicker)) { _ in
            showSpeedPicker = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .wavpubDebugEpisodeFromPlayer)) { _ in
            openEpisodeDetail()
        }
        #endif
        .onAppear {
            if appModel.autoOpenLyrics {
                appModel.autoOpenLyrics = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                    showLyrics = true
                }
            }
        }
        .confirmationDialog("删除本地缓存？", isPresented: $showDeleteDownload, titleVisibility: .visible) {
            Button("删除缓存音频", role: .destructive) {
                if let id = player.currentEpisode?.cacheKey { downloads.delete(episodeID: id) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除已下载到本机的音频；逐字稿会保留。")
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(Color.black.opacity(0.30), in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收起播放器")
            Spacer()
        }
    }

    // MARK: Artwork and meta

    private func artwork(episode: Episode, size: CGFloat) -> some View {
        CoverImage(urlString: episode.cover, initial: episode.initial, width: 900, cornerRadius: 24)
            .frame(width: size, height: size)
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
            }
            .shadow(color: .black.opacity(0.34), radius: 28, x: 0, y: 18)
            .accessibilityLabel(episode.cover == nil ? "本期播客封面占位图" : "本期播客封面")
    }

    private func meta(episode: Episode) -> some View {
        VStack(spacing: 6) {
            Button {
                openEpisodeDetail()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(episode.title)
                        .font(.title3.weight(.heavy))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .shadow(color: .black.opacity(0.30), radius: 6, x: 0, y: 2)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看本期详情：\(episode.title)")
            HStack(spacing: 6) {
                Text(episode.showTitle)
                if let category = episode.categoryName {
                    Text("·")
                    Text(category)
                }
                if player.usingLocalFile {
                    Text("· 本地缓存")
                }
            }
            .font(.caption)
            .foregroundStyle(.white.opacity(0.70))
            .lineLimit(1)
            .shadow(color: .black.opacity(0.24), radius: 5, x: 0, y: 2)
        }
    }

    // MARK: Transcript panel

    /// Fixed, masked multi-line transcript window styled like the full lyrics
    /// screen. Only finalized lines are used so provisional text never flickers.
    private var transcriptPanel: some View {
        let lines = transcripts.lines
        let active = transcriptActiveIndex
        let focusedID: String? = {
            guard !lines.isEmpty else { return nil }
            if active >= 0, active < lines.count { return lines[active].id }
            return lines.first?.id
        }()
        return ZStack {
            if lines.isEmpty {
                Text(transcriptPlaceholder)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .padding(.horizontal, 18)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            Color.clear.frame(height: 22)
                            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                                PlayerTranscriptLineRow(line: line, state: transcriptRowState(index, active))
                                    .id(line.id)
                            }
                            Color.clear.frame(height: 22)
                        }
                    }
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0),
                                .init(color: .black, location: 0.16),
                                .init(color: .black, location: 0.84),
                                .init(color: .clear, location: 1)
                            ],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
                    .onAppear {
                        if let focusedID { proxy.scrollTo(focusedID, anchor: .center) }
                    }
                    .onChange(of: focusedID) { _, newValue in
                        guard let newValue else { return }
                        withAnimation(.easeInOut(duration: 0.38)) {
                            proxy.scrollTo(newValue, anchor: .center)
                        }
                    }
                }
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { showLyrics = true })
        .accessibilityElement(children: .combine)
        .accessibilityLabel("逐字稿，点击查看全文")
        .accessibilityAddTraits(.isButton)
    }

    private var transcriptPlaceholder: String {
        guard transcripts.episodeID == player.currentEpisode?.cacheKey else { return "正在准备逐字稿…" }
        switch transcripts.status {
        case .loading: return transcripts.statusMessage.isEmpty ? "正在读取逐字稿…" : transcripts.statusMessage
        case .transcribing: return transcripts.statusMessage.isEmpty ? "正在本机转写中…" : transcripts.statusMessage
        case .needsLocal: return transcripts.statusMessage.isEmpty ? "这期还没有逐字稿，点击查看" : transcripts.statusMessage
        case .failed: return transcripts.statusMessage.isEmpty ? "逐字稿生成失败，点击查看" : transcripts.statusMessage
        case .ready: return "逐字稿为空"
        case .none: return "正在准备逐字稿…"
        }
    }

    private var transcriptActiveIndex: Int {
        let lines = transcripts.lines
        guard !lines.isEmpty, transcripts.episodeID == player.currentEpisode?.cacheKey else { return -1 }
        let time = clock.currentTime + 0.12
        guard let first = lines.first, time >= first.start else { return -1 }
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

    private func transcriptRowState(_ index: Int, _ active: Int) -> LyricLineState {
        if active < 0 { return .upcoming }
        if index < active { return .past }
        if index == active { return .active }
        return .upcoming
    }

    /// Closes the full-screen player and lets the root present the native
    /// episode detail; presenting it as a sheet from inside the full-screen
    /// cover deadlocked the presentation.
    private func openEpisodeDetail() {
        guard let episode = player.currentEpisode else { return }
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            appModel.presentedEpisode = episode
        }
    }

    private var lyricsBadge: String {
        if transcripts.episodeID != player.currentEpisode?.cacheKey { return "准备中" }
        switch transcripts.status {
        case .ready: return transcripts.source == .vtt ? "VTT 逐字稿" : "本机逐字稿"
        case .transcribing: return "本机转写中"
        case .loading: return "读取中"
        case .needsLocal: return "本机生成"
        case .failed: return "转写失败"
        case .none: return "准备中"
        }
    }

    // MARK: Progress

    private var progressArea: some View {
        VStack(spacing: 6) {
            ScrubBar(
                value: dragValue ?? min(clock.currentTime, max(clock.duration, 1)),
                range: max(clock.duration, 1),
                onEditingChanged: { editing in
                    if !editing {
                        if let value = dragValue { player.seek(to: value) }
                        dragValue = nil
                    }
                },
                onScrub: { dragValue = $0 }
            )
            HStack {
                Text(TimeFormat.clock(dragValue ?? clock.currentTime))
                Spacer()
                Text("-\(TimeFormat.clock(max(0, clock.duration - (dragValue ?? clock.currentTime))))")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.62))
        }
    }

    // MARK: Transport

    private var transport: some View {
        HStack(spacing: 34) {
            Button {
                player.skipBackward()
            } label: {
                SkipGlyph(direction: .backward, seconds: settings.skipBackward, size: 34)
                    .frame(width: 58, height: 58)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("后退 \(settings.skipBackward) 秒")

            Button {
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle().fill(.white)
                    if player.isLoading {
                        ProgressView().tint(.wpPurple)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(Color(hex: "#1b1735"))
                            .offset(x: player.isPlaying ? 0 : 2)
                    }
                }
                .frame(width: 76, height: 76)
                .shadow(color: .black.opacity(0.25), radius: 16, x: 0, y: 8)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")

            Button {
                player.skipForward()
            } label: {
                SkipGlyph(direction: .forward, seconds: settings.skipForward, size: 34)
                    .frame(width: 58, height: 58)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("快进 \(settings.skipForward) 秒")
        }
    }

    // MARK: Bottom row

    private func bottomRow(episode: Episode) -> some View {
        HStack(spacing: 10) {
            Button {
                showSpeedPicker = true
            } label: {
                HStack(spacing: 4) {
                    Text(rateLabel)
                        .font(.footnote.weight(.bold).monospacedDigit())
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.65))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(minWidth: 72)
                .frame(height: 40)
                .playerCapsuleControl()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("播放速度 \(rateLabel)，点击选择")

            Spacer()

            Button {
                handleDownloadTap(episode: episode)
            } label: {
                HStack(spacing: 6) {
                    downloadIcon(episode: episode)
                    Text(downloadLabel(episode: episode))
                        .font(.footnote.weight(.bold))
                        .monospacedDigit()
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 40)
                .playerCapsuleControl()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(downloadLabel(episode: episode))
        }
        .overlay(alignment: .top) {
            if let error = player.errorMessage {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(Color(hex: "#ffd39a"))
                    .offset(y: -24)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
        }
    }

    /// Opaque compact sheet for playback speed. Replaces the system
    /// liquid-glass Menu, whose popup flickered while the player view was
    /// re-rendered on playback ticks.
    private var speedPickerSheet: some View {
        VStack(spacing: 16) {
            Text("播放速度")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white.opacity(0.72))
                .padding(.top, 18)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                ForEach(Self.rateOptions, id: \.self) { value in
                    let selected = abs(player.rate - value) < 0.001
                    Button {
                        player.setRate(value)
                        showSpeedPicker = false
                    } label: {
                        Text(rateText(value))
                            .font(.headline.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .fill(selected ? Color.wpPurple.opacity(0.9) : Color.white.opacity(0.08))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .strokeBorder(Color.white.opacity(selected ? 0.36 : 0.12), lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("播放速度 \(rateText(value))")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 20)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(hex: "#201b38").ignoresSafeArea())
        .presentationDetents([.height(236)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(hex: "#201b38"))
        .preferredColorScheme(.dark)
    }

    private static let rateOptions: [Float] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0]

    private var rateLabel: String { rateText(player.rate) }

    private func rateText(_ value: Float) -> String {
        let number = Double(value)
        if number == number.rounded() { return "\(Int(number))×" }
        var text = String(format: "%.2f", number)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text + "×"
    }

    private func downloadLabel(episode: Episode) -> String {
        switch downloads.phase(for: episode.cacheKey) {
        case .completed: return "已缓存本机"
        case .downloading:
            let progress = downloads.activeState(for: episode.cacheKey)?.progress ?? 0
            return progress > 0 ? "缓存中 \(Int(progress * 100))%" : "缓存中…"
        case .failed: return "重试缓存"
        default: return downloads.activeState(for: episode.cacheKey)?.phase == .downloading ? "缓存中…" : "缓存到本机"
        }
    }

    @ViewBuilder
    private func downloadIcon(episode: Episode) -> some View {
        switch downloads.phase(for: episode.cacheKey) {
        case .completed: Image(systemName: "checkmark.circle.fill")
        case .downloading: Image(systemName: "stop.circle")
        case .failed: Image(systemName: "arrow.clockwise.circle")
        default: Image(systemName: "arrow.down.circle")
        }
    }

    private func handleDownloadTap(episode: Episode) {
        switch downloads.phase(for: episode.cacheKey) {
        case .notDownloaded:
            downloads.startDownload(episode: episode)
        case .downloading:
            downloads.cancelDownload(episodeID: episode.cacheKey)
        case .completed:
            showDeleteDownload = true
        case .failed:
            downloads.clearFailure(for: episode.cacheKey)
            downloads.startDownload(episode: episode)
        case .paused:
            downloads.startDownload(episode: episode)
        }
    }
}

// MARK: - Shared player components

/// Loads the cached, cover-derived colour field shared by the now-playing
/// screen and full-screen transcript. Reusing the same loader keeps the two
/// screens visually continuous when the transcript is presented.
@MainActor
final class CoverBackdropModel: ObservableObject {
    @Published private(set) var image: UIImage?
    private var loadedCover: String?
    private var task: Task<Void, Never>?

    func load(cover: String?) {
        let key = cover?.trimmed ?? ""
        if key == loadedCover { return }
        task?.cancel()
        loadedCover = key
        guard !key.isEmpty, let url = coverURL(key, width: 240) else {
            image = nil
            return
        }
        if let cached = CoverImageCache.shared.cachedBlurredBackdrop(for: url, pixel: 128) {
            image = cached
            return
        }
        task = Task { [weak self] in
            let loaded = await CoverImageCache.shared.blurredBackdrop(for: url, pixel: 128)
            guard !Task.isCancelled, let self, self.loadedCover == key else { return }
            self.image = loaded
            if loaded == nil { self.loadedCover = nil }
        }
    }
}

struct PlayerBackdrop: View {
    let episode: Episode?
    var coverImage: UIImage? = nil

    var body: some View {
        ZStack {
            if let coverImage {
                // Apple Music-style: full-screen Gaussian bloom derived from
                // the cover colors, with a soft centre and darkened edges so
                // the artwork stays vivid while white text remains legible.
                Color.clear
                    .overlay {
                        Image(uiImage: coverImage)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                    }
                    .clipped()
                    .overlay {
                        RadialGradient(
                            colors: [.clear, .black.opacity(0.28)],
                            center: .center,
                            startRadius: 90,
                            endRadius: 350
                        )
                    }
                    .overlay(
                        LinearGradient(
                            stops: [
                                .init(color: .black.opacity(0.34), location: 0),
                                .init(color: .black.opacity(0.18), location: 0.20),
                                .init(color: .black.opacity(0.30), location: 0.56),
                                .init(color: .black.opacity(0.46), location: 0.84),
                                .init(color: .black.opacity(0.58), location: 1)
                            ],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
            } else {
                fallbackBackdrop
            }
        }
        .ignoresSafeArea()
    }

    private var fallbackBackdrop: some View {
        let colors = backdropColors
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            // Overlay keeps the glow circles out of the layout size: a plain
            // ZStack would grow past the screen width and push player content.
            .overlay {
                ZStack {
                    Circle()
                        .fill(RadialGradient(
                            colors: [Color(hex: "#8f7be0").opacity(0.35), Color(hex: "#8f7be0").opacity(0)],
                            center: .center, startRadius: 0, endRadius: 180
                        ))
                        .frame(width: 520, height: 520)
                        .offset(x: 120, y: -260)
                    Circle()
                        .fill(RadialGradient(
                            colors: [Color(hex: "#2d255b").opacity(0.55), Color(hex: "#2d255b").opacity(0)],
                            center: .center, startRadius: 0, endRadius: 210
                        ))
                        .frame(width: 600, height: 600)
                        .offset(x: -150, y: 300)
                }
            }
            .clipped()
            .ignoresSafeArea()
    }

    private var backdropColors: [Color] {
        if let palette = episode?.palette, palette.count >= 3 {
            return [Color(hex: palette[0]), Color(hex: palette[2]), Color(hex: palette[1])].map { $0.opacity(0.95) }
        }
        return [Color(hex: "#2c2554"), Color(hex: "#17132c"), Color(hex: "#0a0818")]
    }
}

/// Current-line transcript row for the full player, matching the lyric screen.
private struct PlayerTranscriptLineRow: View {
    let line: TranscriptLine
    let state: LyricLineState

    var body: some View {
        Text(line.text)
            .font(.system(size: state == .active ? 22 : 19, weight: state == .active ? .heavy : .bold, design: .rounded))
            .foregroundStyle(color)
            .lineSpacing(3)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.easeInOut(duration: 0.22), value: state)
    }

    private var color: Color {
        switch state {
        case .active: return .white
        case .past: return .white.opacity(0.30)
        case .upcoming: return .white.opacity(0.56)
        }
    }
}

/// Custom compact scrubber with a small thumb and white fill, used on dark player surfaces.
struct ScrubBar: View {
    let value: Double
    let range: Double
    let onEditingChanged: (Bool) -> Void
    let onScrub: (Double) -> Void

    @State private var isDragging = false

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let fraction = min(1, max(0, value / max(range, 0.001)))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.22)).frame(height: 5)
                Capsule().fill(Color.white).frame(width: max(5, width * fraction), height: 5)
                Circle()
                    .fill(Color.white)
                    .frame(width: isDragging ? 18 : 14, height: isDragging ? 18 : 14)
                    .shadow(color: .black.opacity(0.3), radius: 4, x: 0, y: 2)
                    .offset(x: width * fraction - (isDragging ? 9 : 7))
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        if !isDragging {
                            isDragging = true
                            onEditingChanged(true)
                        }
                        let fraction = min(1, max(0, gesture.location.x / width))
                        onScrub(fraction * range)
                    }
                    .onEnded { gesture in
                        let fraction = min(1, max(0, gesture.location.x / width))
                        onScrub(fraction * range)
                        isDragging = false
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: 28)
        .accessibilityElement()
        .accessibilityLabel("播放进度")
        .accessibilityValue("\(TimeFormat.clock(value))，共 \(TimeFormat.clock(range))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                onScrub(min(range, value + max(5, range * 0.05)))
                onEditingChanged(false)
            case .decrement:
                onScrub(max(0, value - max(5, range * 0.05)))
                onEditingChanged(false)
            @unknown default: break
            }
        }
    }
}

enum SkipDirection {
    case forward
    case backward
}

/// Circular skip affordance that displays a custom number of seconds.
struct SkipGlyph: View {
    let direction: SkipDirection
    let seconds: Int
    var size: CGFloat = 34
    var color: Color = .white

    var body: some View {
        ZStack {
            Image(systemName: direction == .forward ? "goforward" : "gobackward")
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(color)
            Text("\(seconds)")
                .font(.system(size: size * 0.30, weight: .heavy, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .frame(width: size * 0.54)
        }
    }
}

private extension View {
    /// Subtle dark-purple capsule used by the player's bottom row controls.
    func playerCapsuleControl() -> some View {
        self
            .background(Color.white.opacity(0.09), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.18), radius: 8, x: 0, y: 4)
    }
}

private struct TransportGlow: ViewModifier {
    func body(content: Content) -> some View {
        content.glassEffect(.regular.interactive(), in: Circle())
    }
}
