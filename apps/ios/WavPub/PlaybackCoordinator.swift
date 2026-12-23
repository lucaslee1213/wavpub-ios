import Foundation
import Combine

/// Single entry point for starting or resuming playback from any screen.
/// Applies cached RSS metadata (VTT/chapters) and, when signed in to a WavPub
/// account, resumes from the synced position without requiring a subscription.
@MainActor
final class PlaybackCoordinator: ObservableObject {
    let player: PlayerModel
    let appModel: AppModel
    let account: WavPubAccountStore
    let metadataResolver: EpisodeMetadataResolver

    init(player: PlayerModel, appModel: AppModel, account: WavPubAccountStore, metadataResolver: EpisodeMetadataResolver) {
        self.player = player
        self.appModel = appModel
        self.account = account
        self.metadataResolver = metadataResolver
    }

    /// - Parameters:
    ///   - startAt: explicit seek target (chapter / mention timestamp). When nil,
    ///     the synced WavPub account position is used if available.
    ///   - openPlayer: present the full-screen player after starting.
    func play(_ episode: Episode, startAt: Double? = nil, openPlayer: Bool = true) {
        var target = metadataResolver.applyCachedMetadata(to: episode)
        if target.feedURL == nil { target.feedURL = episode.feedURL }
        let sameEpisode = player.currentEpisode?.cacheKey == target.cacheKey

        if sameEpisode {
            if let startAt {
                player.seek(to: startAt)
            }
            if !player.isPlaying {
                player.play()
            }
        } else {
            player.play(target)
            if let startAt {
                player.seek(to: startAt)
            } else if let resume = account.resumePosition(for: target) {
                player.seek(to: resume)
            }
        }

        if openPlayer {
            appModel.showingPlayer = true
        }
    }
}
