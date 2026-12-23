import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var account: WavPubAccountStore

    @State private var showDeleteAll = false
    @State private var selectedListenerEpisode: ListenerEpisode?

    var body: some View {
        NavigationStack(path: $appModel.libraryPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    accountSection
                    if account.isLoggedIn {
                        accountQueueSection
                        accountRecentSection
                    }
                    downloadsSection
                    moreMenuSection
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 36)
            }
            .background(Color.wpBackground)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .toolbar(.hidden, for: .navigationBar)
            .confirmationDialog("删除全部离线音频？", isPresented: $showDeleteAll, titleVisibility: .visible) {
                Button("删除全部缓存音频", role: .destructive) { downloads.deleteAll() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("逐字稿与收听记录会保留；音频之后可以重新缓存。")
            }
            .sheet(isPresented: $appModel.showLoginSheet) {
                WavPubLoginView { token, refresh in
                    Task { await account.login(token: token, refreshToken: refresh) }
                }
            }
            .sheet(item: $selectedListenerEpisode) { item in
                EpisodeDetailView(episode: item.libraryEpisode)
            }
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case .settings: SettingsView()
                case .about: AboutView()
                }
            }
        }
    }

    // MARK: WavPub account

    private var accountSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "声湃账号", subtitle: "登录后同步进度、已听完状态与待播。")
            if account.isLoggedIn, let user = account.user {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        accountAvatar(user)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.displayName).font(.headline.weight(.bold)).foregroundStyle(Color.wpInk).lineLimit(1)
                            if !user.subtitle.isEmpty {
                                Text(user.subtitle).font(.caption).foregroundStyle(Color.wpMuted).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 4)
                        if account.isRestoring || account.isSyncing || account.isReporting {
                            ProgressView().scaleEffect(0.85)
                        } else {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.wpSuccess)
                        }
                    }
                    FlowLayout(spacing: 7, lineSpacing: 7) {
                        TagChip(text: "已登录声湃账号", tint: Color.wpSuccess, background: Color.wpSuccessBg)
                        if let last = account.lastSyncAt {
                            TagChip(text: "上次同步 \(last.formatted(date: .omitted, time: .shortened))", tint: .wpBody, background: Color.wpChip)
                        } else {
                            TagChip(text: "等待首次同步", tint: .wpMuted, background: Color.wpChip)
                        }
                        if account.isReporting {
                            TagChip(text: "正在上报进度", tint: .wpPurple, background: .wpPurpleLight)
                        }
                    }
                    if let notice = account.syncNotice, !notice.isEmpty {
                        Label(notice, systemImage: "info.circle.fill")
                            .font(.caption)
                            .foregroundStyle(Color.wpWarning)
                            .lineSpacing(2)
                    }
                    HStack(spacing: 10) {
                        Button {
                            Task {
                                await account.syncNow()
                            }
                        } label: {
                            Label(account.isSyncing ? "同步中…" : "立即同步", systemImage: "arrow.triangle.2.circlepath")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PillButtonStyle(filled: true))
                        .disabled(account.isSyncing)

                        Button {
                            Task { await account.logout() }
                        } label: {
                            Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PillButtonStyle(filled: false))
                    }
                    Text("官方登录页登录，令牌只存本机钥匙串；退出时自动清除登录数据。")
                        .font(.caption2).foregroundStyle(Color.wpFaint).lineSpacing(2)
                }
                .wpCard(padding: 15, radius: 18)
            } else {
                VStack(alignment: .leading, spacing: 11) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "person.crop.circle.badge.checkmark")
                            .font(.title2).foregroundStyle(Color.wpPurple)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("登录声湃账号").font(.subheadline.weight(.bold)).foregroundStyle(Color.wpInk)
                            Text("跨设备同步进度、已听完状态和待播列表；不登录也能播放和读取 VTT。")
                                .font(.caption).foregroundStyle(Color.wpMuted).lineSpacing(2)
                        }
                    }
                    if let notice = account.syncNotice, !notice.isEmpty {
                        Label(notice, systemImage: "info.circle.fill")
                            .font(.caption).foregroundStyle(Color.wpWarning).lineSpacing(2)
                    }
                    Button {
                        appModel.showLoginSheet = true
                    } label: {
                        Label(account.isRestoring ? "正在恢复登录…" : "登录声湃账号", systemImage: "person.crop.circle.badge.checkmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PillButtonStyle(filled: true))
                    .disabled(account.isRestoring)
                    Text("在 wav.pub 官方登录页完成，令牌只保存在本机钥匙串。")
                        .font(.caption2).foregroundStyle(Color.wpFaint).lineSpacing(2)
                }
                .wpCard(padding: 15, radius: 18)
            }
        }
    }

    @ViewBuilder
    private func accountAvatar(_ user: WavPubUser) -> some View {
        let initial = String(user.displayName.prefix(1))
        if let url = URL(string: user.avatar), !user.avatar.isEmpty {
            AsyncImage(url: url) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    avatarPlaceholder(initial)
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(Circle())
        } else {
            avatarPlaceholder(initial)
        }
    }

    private func avatarPlaceholder(_ initial: String) -> some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [.wpPurple, Color(hex: "#8a76d6")], startPoint: .topLeading, endPoint: .bottomTrailing))
            Text(initial.isEmpty ? "湃" : initial).font(.headline.weight(.heavy)).foregroundStyle(.white)
        }
        .frame(width: 48, height: 48)
    }

    private var accountQueueSection: some View {
        accountListenerSection(
            kind: .queue,
            title: "待播列表",
            subtitle: account.queue.isEmpty
                ? "还没有待播单集"
                : (account.queue.count > 1 ? "\(account.queue.count) 期 · 拖动右侧把手调整顺序，自动同步账号" : "1 期 · 已同步到你的声湃账号"),
            icon: "text.badge.plus",
            items: account.queue
        )
    }

    private var accountRecentSection: some View {
        accountListenerSection(
            kind: .recent,
            title: "最近收听",
            subtitle: account.recent.isEmpty ? "还没有收听记录" : "\(account.recent.count) 期 · 点击继续播放",
            icon: "clock.arrow.circlepath",
            items: account.recent
        )
    }

    private func accountListenerSection(
        kind: AccountListenerKind,
        title: String,
        subtitle: String,
        icon: String,
        items: [ListenerEpisode]
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.wpPurpleLight)
                    Image(systemName: icon).font(.footnote.weight(.bold)).foregroundStyle(Color.wpPurple)
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.title3.weight(.heavy)).foregroundStyle(Color.wpInk)
                    Text(subtitle).font(.footnote).foregroundStyle(Color.wpMuted).lineLimit(1)
                }
            }
            if items.isEmpty {
                Text(kind == .queue ? "在单集详情页点「加入待播」，这里会按顺序显示。" : "播放过的单集会出现在这里，并同步收听进度。")
                    .font(.footnote).foregroundStyle(Color.wpMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .wpCard(padding: 16, radius: 18)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if kind == .queue {
                            AccountQueueRow(
                                item: item,
                                moveUpTarget: index > 0 ? items[index - 1].id : nil,
                                moveDownTarget: index < items.count - 1 ? items[index + 1].id : nil,
                                onOpen: { selectedListenerEpisode = item }
                            )
                        } else {
                            Button {
                                selectedListenerEpisode = item
                            } label: {
                                AccountListenerRow(item: item, kind: kind)
                            }
                            .buttonStyle(.plain)
                        }
                        if index < items.count - 1 {
                            Divider().overlay(Color.wpBorder).padding(.leading, 64)
                        }
                    }
                }
                .animation(.snappy(duration: 0.25), value: items.map(\.id))
                .wpCard(padding: 10, radius: 18)
            }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("我的").font(.largeTitle.weight(.heavy)).foregroundStyle(Color.wpInk)
            Text("账号同步、离线缓存与更多。")
                .font(.subheadline).foregroundStyle(Color.wpMuted)
        }
    }

    // MARK: Downloads

    private var downloadsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("离线缓存").font(.title3.weight(.heavy)).foregroundStyle(Color.wpInk)
                    Text("只保存在本机，不参与 iCloud 备份。")
                        .font(.footnote).foregroundStyle(Color.wpMuted).lineSpacing(2)
                }
                Spacer(minLength: 8)
                if !downloads.completedRecords.isEmpty {
                    Button("清空") { showDeleteAll = true }
                        .font(.footnote.weight(.semibold)).foregroundStyle(Color.wpWarning).buttonStyle(.plain)
                }
            }
            .wpCard(padding: 16, radius: 18)

            if downloads.completedRecords.isEmpty {
                Text("还没有缓存音频。在播放器或单集详情页点「缓存到本机」。")
                    .font(.footnote).foregroundStyle(Color.wpMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .wpCard(padding: 16)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(downloads.completedRecords.enumerated()), id: \.element.id) { index, record in
                        DownloadRecordRow(record: record)
                        if index < downloads.completedRecords.count - 1 {
                            Divider().overlay(Color.wpBorder).padding(.leading, 58)
                        }
                    }
                }
                .wpCard(padding: 10, radius: 18)
            }

            if let error = downloads.lastError, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(Color.wpWarning)
            }
        }
    }

    // MARK: More (Settings / About)

    private var moreMenuSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "更多", subtitle: "设置与关于")
            VStack(spacing: 0) {
                NavigationLink(value: LibraryRoute.settings) {
                    MoreMenuRow(
                        icon: "gearshape",
                        tint: .wpPurple,
                        background: .wpPurpleLight,
                        title: "设置",
                        subtitle: "快退 \(settings.skipBackward) 秒 · 快进 \(settings.skipForward) 秒 · 本机逐字稿"
                    )
                }
                .buttonStyle(.plain)
                Divider().overlay(Color.wpBorder).padding(.leading, 58)
                NavigationLink(value: LibraryRoute.about) {
                    MoreMenuRow(
                        icon: "info.circle",
                        tint: Color.wpInfoBlue,
                        background: Color.wpInfoBg,
                        title: "关于",
                        subtitle: "版本 \(appVersion) · 数据来源与协议"
                    )
                }
                .buttonStyle(.plain)
            }
            .wpCard(padding: 10, radius: 18)
        }
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }

}

// MARK: - Library components

private enum AccountListenerKind {
    case queue
    case recent
}

private struct AccountListenerRow: View {
    let item: ListenerEpisode
    let kind: AccountListenerKind
    var showsChevron: Bool = true

    private var progress: ServerProgress { item.listenProgress }
    private var fraction: Double { progress.finished ? 1 : progress.fraction }
    private var showName: String? {
        guard let value = item.showTitle?.trimmed, !value.isEmpty else { return nil }
        return value
    }
    private var hasRecentProgress: Bool {
        kind == .recent && (progress.finished || progress.pos > 0)
    }
    private var queueMeta: String {
        let duration = item.durationText ?? (item.durationSec > 0 ? TimeFormat.chineseDuration(item.durationSec) : "")
        return [showName, duration.isEmpty ? nil : duration].compactMap { $0 }.joined(separator: " · ")
    }
    private var recentStatus: String {
        if progress.finished { return "已听完" }
        if progress.dur > 0 {
            let remaining = max(1, Int(ceil((progress.dur - progress.pos) / 60)))
            return "已听 \(Int(fraction * 100))% · 还剩 \(remaining) 分钟"
        }
        return "听到 \(TimeFormat.clock(progress.pos))"
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            CoverImage(
                urlString: item.cover,
                initial: String((showName ?? item.title).prefix(1)),
                width: 104,
                cornerRadius: 11
            )
            .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.wpInk)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if kind == .queue {
                    if !queueMeta.isEmpty {
                        Text(queueMeta)
                            .font(.caption2)
                            .foregroundStyle(Color.wpMuted)
                            .lineLimit(1)
                    }
                } else {
                    if hasRecentProgress {
                        ProgressView(value: fraction)
                            .progressViewStyle(.linear)
                            .tint(Color.wpPurple)
                            .frame(height: 4)
                        Text(recentStatus)
                            .font(.caption2)
                            .foregroundStyle(progress.finished ? Color.wpSuccess : Color.wpMuted)
                            .lineLimit(1)
                    } else {
                        let fallback = [showName, item.durationText].compactMap { $0 }.joined(separator: " · ")
                        if !fallback.isEmpty {
                            Text(fallback)
                                .font(.caption2)
                                .foregroundStyle(Color.wpMuted)
                                .lineLimit(1)
                        }
                    }
                }
            }
            Spacer(minLength: 4)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.wpFaint)
            }
        }
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct AccountQueueRow: View {
    @EnvironmentObject private var account: WavPubAccountStore
    let item: ListenerEpisode
    let moveUpTarget: String?
    let moveDownTarget: String?
    let onOpen: () -> Void

    @State private var isDropTargeted = false

    var body: some View {
        HStack(spacing: 2) {
            Button(action: onOpen) {
                AccountListenerRow(item: item, kind: .queue, showsChevron: false)
            }
            .buttonStyle(.plain)

            Image(systemName: "line.3.horizontal")
                .font(.footnote.weight(.bold))
                .foregroundStyle(isDropTargeted ? Color.wpPurple : Color.wpMuted)
                .frame(width: 28, height: 44)
                .contentShape(Rectangle())
                .draggable(item.id) {
                    dragPreview
                }
                .accessibilityLabel("拖动调整 \(item.title) 的顺序")

            Menu {
                if let moveUpTarget {
                    Button {
                        Task { await account.moveQueueItem(item.id, to: moveUpTarget) }
                    } label: {
                        Label("上移", systemImage: "arrow.up")
                    }
                }
                if let moveDownTarget {
                    Button {
                        Task { await account.moveQueueItem(item.id, to: moveDownTarget) }
                    } label: {
                        Label("下移", systemImage: "arrow.down")
                    }
                }
                if moveUpTarget != nil || moveDownTarget != nil {
                    Divider()
                }
                Button(role: .destructive) {
                    Task { await account.removeFromQueue(item) }
                } label: {
                    Label("移出待播", systemImage: "minus.circle")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Color.wpMuted)
                    .frame(width: 30, height: 38)
                    .contentShape(Rectangle())
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isDropTargeted ? Color.wpPurpleLight : Color.clear)
        )
        .dropDestination(for: String.self) { payload, _ in
            guard let sourceID = payload.first,
                  sourceID != item.id,
                  account.queue.contains(where: { $0.id == sourceID }) else { return false }
            Task { await account.moveQueueItem(sourceID, to: item.id) }
            return true
        } isTargeted: { targeted in
            withAnimation(.easeOut(duration: 0.15)) {
                isDropTargeted = targeted
            }
        }
    }

    private var dragPreview: some View {
        HStack(spacing: 10) {
            CoverImage(
                urlString: item.cover,
                initial: String((item.showTitle ?? item.title).prefix(1)),
                width: 80,
                cornerRadius: 9
            )
            .frame(width: 40, height: 40)
            Text(item.title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.wpInk)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .padding(10)
        .frame(maxWidth: 260, alignment: .leading)
        .background(Color.wpCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.wpBorder, lineWidth: 0.8)
        )
    }
}

private struct DownloadRecordRow: View {
    @EnvironmentObject private var downloads: DownloadManager
    let record: DownloadRecord

    var body: some View {
        HStack(spacing: 10) {
            CoverImage(urlString: record.cover, initial: String(record.showTitle.prefix(1)), width: 108, cornerRadius: 10)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title).font(.footnote.weight(.semibold)).foregroundStyle(Color.wpInk).lineLimit(2)
                Text("\(record.showTitle) · \(ByteCountFormatter.string(fromByteCount: record.totalBytes, countStyle: .file))")
                    .font(.caption2).foregroundStyle(Color.wpMuted).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(role: .destructive) {
                downloads.delete(episodeID: record.episodeID)
            } label: {
                Image(systemName: "trash")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.wpWarning)
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除 \(record.title) 的本地缓存")
        }
        .padding(.vertical, 8)
    }
}

private struct MoreMenuRow: View {
    let icon: String
    let tint: Color
    let background: Color
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(background)
                Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(tint)
            }
            .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.bold)).foregroundStyle(Color.wpInk)
                Text(subtitle).font(.caption).foregroundStyle(Color.wpMuted).lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Color.wpFaint)
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
    }
}
