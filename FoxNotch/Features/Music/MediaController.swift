import AppKit
import Observation

/// Combines all media sources into one "now playing" state.
///
/// When several apps have a track loaded, the one that is playing wins; if
/// none is playing, the one that changed most recently is shown.
@MainActor
@Observable
final class MediaController {
    private(set) var nowPlaying: NowPlaying?
    /// Apps whose Automation permission was declined.
    private(set) var automationDeniedApps: [String] = []

    @ObservationIgnored var onNowPlayingChange: ((NowPlaying?) -> Void)?
    @ObservationIgnored private let sources: [MediaSource]
    @ObservationIgnored private var states: [String: NowPlaying] = [:]

    static func defaultSources() -> [MediaSource] {
        [AppleMusicSource(), SpotifySource()]
    }

    init(sources: [MediaSource]? = nil) {
        self.sources = sources ?? Self.defaultSources()
    }

    var supportedAppNames: [String] { sources.map(\.appName) }

    func start() {
        for source in sources {
            let id = source.bundleID
            source.onChange = { [weak self] state in
                self?.sourceChanged(id, state)
            }
            source.start()
        }
    }

    func stop() {
        sources.forEach { $0.stop() }
        states.removeAll()
        nowPlaying = nil
        automationDeniedApps = []
    }

    func send(_ command: MediaCommand) {
        guard let current = nowPlaying,
              let source = sources.first(where: { $0.bundleID == current.sourceID }) else { return }
        // Optimistic UI: reflect the press at once; the player's own update
        // follows and corrects it if needed.
        if var state = states[current.sourceID] {
            switch command {
            case .playPause:
                if let elapsed = state.elapsed(at: .now) {
                    state.elapsed = elapsed
                    state.elapsedAt = .now
                }
                state.isPlaying.toggle()
            case .toggleShuffle:
                state.shuffle = state.shuffle.map { !$0 }
            case .cycleRepeat:
                // Spotify only has on/off.
                state.repeatMode = state.repeatMode.map { current.sourceID == "com.spotify.client" ? ($0 == .off ? .all : .off) : $0.next }
            case .next, .previous:
                break
            }
            sourceChanged(current.sourceID, state)
        }
        source.send(command)
    }

    func openSourceApp() {
        guard let id = nowPlaying?.sourceID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    #if DEBUG
    /// Debug snapshots only: sets a track without any media app.
    func debugInject(_ state: NowPlaying) {
        sourceChanged(state.sourceID, state)
    }
    #endif

    private func sourceChanged(_ id: String, _ state: NowPlaying?) {
        states[id] = state
        let denied = sources.filter(\.isAutomationDenied).map(\.appName)
        if denied != automationDeniedApps { automationDeniedApps = denied }

        let all = Array(states.values)
        let next = all.filter(\.isPlaying).max { $0.updatedAt < $1.updatedAt }
            ?? all.max { $0.updatedAt < $1.updatedAt }
        if next != nowPlaying {
            if next?.trackID != nowPlaying?.trackID || next?.isPlaying != nowPlaying?.isPlaying {
                Log.music.info("Now playing: \(next.map { "\($0.appName) \($0.isPlaying ? "playing" : "paused")" } ?? "nothing", privacy: .public) — \(next?.title ?? "", privacy: .private)")
            }
            nowPlaying = next
            onNowPlayingChange?(next)
        }
    }
}
