import SwiftUI

extension FeatureID {
    static let music = FeatureID("music")
}

/// Music: shows the current track around the notch while media plays, and a
/// full player when the island is expanded.
@MainActor
final class MusicFeature: IslandFeature {
    let id = FeatureID.music
    let title = "Music"
    let symbolName = "music.note"
    let summary = "Shows what's playing in Music and Spotify, with playback controls."
    let expandedContentHeight: CGFloat = 124

    /// How long a paused track stays around the notch before it collapses.
    static let pausedLinger: Duration = .seconds(5)

    let media = MediaController()
    private weak var host: IslandHost?
    private var hideTask: Task<Void, Never>?
    private var isLiveShown = false

    func activate(host: IslandHost) {
        self.host = host
        media.onNowPlayingChange = { [weak self] state in
            self?.nowPlayingChanged(state)
        }
        media.start()
    }

    func deactivate() {
        hideTask?.cancel()
        media.stop()
        hideLiveActivity()
        host = nil
    }

    #if DEBUG
    /// Debug snapshots only: connects to the island without starting media sources.
    func activateForSnapshot(host: IslandHost) {
        self.host = host
        media.onNowPlayingChange = { [weak self] state in self?.nowPlayingChanged(state) }
    }
    #endif

    func makeExpandedView() -> AnyView {
        AnyView(MusicExpandedView(media: media))
    }

    private func nowPlayingChanged(_ state: NowPlaying?) {
        if let state, state.isPlaying {
            hideTask?.cancel()
            showLiveActivity(state: state, activityState: .active)
        } else if isLiveShown {
            if let state {
                // Paused: reflect real paused state in the Smart Activity Stack while lingering.
                showLiveActivity(state: state, activityState: .paused)
            }
            hideTask?.cancel()
            let delay: Duration = state == nil ? .seconds(1) : Self.pausedLinger
            hideTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: delay)
                guard let self, !Task.isCancelled, self.media.nowPlaying?.isPlaying != true else { return }
                self.hideLiveActivity()
            }
        }
    }

    private func showLiveActivity(state: NowPlaying?, activityState: ActivityState) {
        isLiveShown = true
        let subtitle: String? = state.map { track in
            let artist = track.displayArtist
            return artist.isEmpty ? track.title : "\(track.title) — \(artist)"
        }
        host?.setLiveActivity(
            LiveActivity(
                priority: ActivityPriority.music,
                leadingWidth: 44,
                trailingWidth: 44,
                leading: AnyView(MusicCompactLeading(media: media)),
                trailing: AnyView(MusicCompactTrailing(media: media)),
                indicator: .music,
                category: .media,
                state: activityState,
                subtitle: subtitle
            ),
            for: id
        )
    }

    private func hideLiveActivity() {
        isLiveShown = false
        host?.setLiveActivity(nil, for: id)
    }
}
