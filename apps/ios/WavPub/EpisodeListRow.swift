import SwiftUI

struct EpisodeListRow: View {
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var account: WavPubAccountStore
    let episode: Episode
    var metaOverride: String? = nil
    let onOpen: () -> Void
    let onPlay: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            HStack(alignment: .top, spacing: 11) {
                CoverImage(urlString: episode.cover, initial: episode.initial, width: 140)
                    .frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                Text(episode.title)
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Color.wpInk)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(metaOverride ?? "\(episode.showTitle) · \(episode.dateText) · \(episode.durationText)")
                    .font(.caption2)
                    .foregroundStyle(Color.wpMuted)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if episode.hasRSSVTT {
                        TagChip(text: "VTT", tint: Color.wpSuccess, background: Color.wpSuccessBg)
                    }
                    if downloads.localURL(for: episode.cacheKey) != nil {
                        TagChip(text: "已缓存", tint: .wpPurple, background: .wpPurpleLight)
                    }
                    if let status = downloads.activeState(for: episode.cacheKey), status.phase == .downloading {
                        TagChip(text: "缓存中 \(Int(status.progress * 100))%", tint: .wpPurple, background: .wpPurpleLight)
                    }
                    if let state = account.listenState(for: episode) {
                        if state.finished {
                            TagChip(text: "已听完", tint: Color.wpSuccess, background: Color.wpSuccessBg)
                        } else if state.pos > 0 {
                            TagChip(text: "已听 \(Int(state.fraction * 100))%", tint: Color.wpWarning, background: Color.wpWarnBg)
                        }
                    }
                }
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
        .padding(.vertical, 9)
    }
}
