import AppKit

/// Spotify desktop app.
///
/// - Track info: `com.spotify.client.PlaybackStateChanged` distributed notification.
/// - Position, artwork URL, controls: AppleScript (needs Automation permission).
/// - Artwork image: downloaded from Spotify's own image CDN (i.scdn.co).
@MainActor
final class SpotifySource: ScriptablePlayerSource {
    init() {
        super.init(bundleID: "com.spotify.client", appName: "Spotify", notificationName: "com.spotify.client.PlaybackStateChanged")
    }

    override func parse(notification info: [AnyHashable: Any]) -> NowPlaying? {
        let state = (info["Player State"] as? String) ?? ""
        guard state == "Playing" || state == "Paused" else { return nil }
        let title = info["Name"] as? String ?? ""
        let artist = info["Artist"] as? String ?? ""
        let position = (info["Playback Position"] as? NSNumber)?.doubleValue
        return NowPlaying(
            sourceID: bundleID,
            appName: appName,
            title: title,
            artist: artist,
            album: info["Album"] as? String ?? "",
            trackID: info["Track ID"] as? String ?? "\(title)|\(artist)",
            isPlaying: state == "Playing",
            duration: NowPlaying.seconds(fromMilliseconds: info["Duration"]),
            elapsed: position,
            elapsedAt: .now
        )
    }

    override var stateScript: String {
        """
        tell application id "com.spotify.client"
            try
                if player state is stopped then return {"stopped"}
                set t to current track
                return {(player state as text), (name of t), (artist of t), (album of t), ((duration of t) / 1000), (player position), (id of t), (artwork url of t), shuffling, repeating}
            on error
                return {"stopped"}
            end try
        end tell
        """
    }

    override func parse(script result: NSAppleEventDescriptor) -> NowPlaying? {
        let items = result.listItems
        guard items.count >= 8, let state = items[0].stringValue, state == "playing" || state == "paused" else {
            return nil
        }
        let title = items[1].stringValue ?? ""
        let artist = items[2].stringValue ?? ""
        let duration = items[4].doubleValue
        return NowPlaying(
            sourceID: bundleID,
            appName: appName,
            title: title,
            artist: artist,
            album: items[3].stringValue ?? "",
            trackID: items[6].stringValue ?? "\(title)|\(artist)",
            isPlaying: state == "playing",
            duration: duration > 0 ? duration : nil,
            elapsed: items[5].doubleValue,
            elapsedAt: .now,
            artworkURL: items[7].stringValue.flatMap(URL.init(string:)),
            // Spotify's scripting reports repeat as on/off only.
            shuffle: items.count > 8 ? items[8].booleanValue : nil,
            repeatMode: items.count > 9 ? (items[9].booleanValue ? .all : .off) : nil
        )
    }

    override func script(for command: MediaCommand) -> String {
        switch command {
        case .playPause: return #"tell application id "com.spotify.client" to playpause"#
        case .next: return #"tell application id "com.spotify.client" to next track"#
        case .previous: return #"tell application id "com.spotify.client" to previous track"#
        case .toggleShuffle: return #"tell application id "com.spotify.client" to set shuffling to not shuffling"#
        case .cycleRepeat: return #"tell application id "com.spotify.client" to set repeating to not repeating"#
        }
    }

    override func loadArtworkData(for track: NowPlaying) async -> Data? {
        guard let url = track.artworkURL, url.scheme == "https" else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return data
        } catch {
            Log.music.error("Spotify artwork download failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
