import AppKit

/// The current track of one media app.
struct NowPlaying: Equatable {
    var sourceID: String
    var appName: String
    var title: String
    var artist: String
    var album: String
    /// Stable per-track key, used to cache artwork.
    var trackID: String
    var isPlaying: Bool
    var duration: TimeInterval?
    /// Playback position at `elapsedAt`.
    var elapsed: TimeInterval?
    var elapsedAt: Date = .now
    var artwork: NSImage?
    var artworkURL: URL?
    /// When play/pause state or track last changed; picks the active source.
    var updatedAt: Date = .now
    /// Player-level settings. `nil` when the player doesn't report them
    /// (then the control is hidden).
    var shuffle: Bool?
    var repeatMode: RepeatMode?
    /// Track tempo, when the player has one (Apple Music's BPM field; often
    /// empty). Used only to pace FOX Companion's dancing.
    var tempoBPM: Double?

    /// Playback position now, extrapolated while playing.
    func elapsed(at date: Date) -> TimeInterval? {
        guard let elapsed else { return nil }
        let value = isPlaying ? elapsed + date.timeIntervalSince(elapsedAt) : elapsed
        if let duration { return min(max(0, value), duration) }
        return max(0, value)
    }

    var displayTitle: String { title.isEmpty ? "Unknown title" : title }
    var displayArtist: String { artist.isEmpty ? appName : artist }
}

enum MediaCommand {
    case playPause, next, previous, toggleShuffle, cycleRepeat
}

enum RepeatMode: Equatable {
    case off, all, one

    /// The order Apple Music uses when the repeat button is pressed.
    var next: RepeatMode {
        switch self {
        case .off: .all
        case .all: .one
        case .one: .off
        }
    }
}
