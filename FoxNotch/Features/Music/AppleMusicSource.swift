import AppKit

/// Apple Music (Music.app).
///
/// - Track info: `com.apple.Music.playerInfo` distributed notification.
/// - Position, artwork, controls: AppleScript (needs Automation permission).
@MainActor
final class AppleMusicSource: ScriptablePlayerSource {
    init() {
        super.init(bundleID: "com.apple.Music", appName: "Apple Music", notificationName: "com.apple.Music.playerInfo")
    }

    override func parse(notification info: [AnyHashable: Any]) -> NowPlaying? {
        let state = (info["Player State"] as? String) ?? ""
        guard state == "Playing" || state == "Paused" else { return nil }
        let title = info["Name"] as? String ?? ""
        let artist = info["Artist"] as? String ?? ""
        let trackID = (info["PersistentID"] as? NSNumber)?.stringValue ?? "\(title)|\(artist)"
        return NowPlaying(
            sourceID: bundleID,
            appName: appName,
            title: title,
            artist: artist,
            album: info["Album"] as? String ?? "",
            trackID: trackID,
            isPlaying: state == "Playing",
            duration: NowPlaying.seconds(fromMilliseconds: info["Total Time"])
        )
    }

    override var stateScript: String {
        """
        tell application id "com.apple.Music"
            try
                if player state is stopped then return {"stopped"}
                set t to current track
                return {(player state as text), (name of t), (artist of t), (album of t), (duration of t), (player position), (persistent ID of t), shuffle enabled, (song repeat as text), (bpm of t)}
            on error
                return {"stopped"}
            end try
        end tell
        """
    }

    override func parse(script result: NSAppleEventDescriptor) -> NowPlaying? {
        let items = result.listItems
        guard items.count >= 7, let state = items[0].stringValue, state == "playing" || state == "paused" else {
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
            trackID: (items[6].stringValue).map { decimalTrackID($0) } ?? "\(title)|\(artist)",
            isPlaying: state == "playing",
            duration: duration > 0 ? duration : nil,
            elapsed: items[5].doubleValue,
            elapsedAt: .now,
            shuffle: items.count > 7 ? items[7].booleanValue : nil,
            repeatMode: items.count > 8 ? Self.repeatMode(items[8].stringValue) : nil,
            tempoBPM: items.count > 9 && items[9].int32Value > 0 ? Double(items[9].int32Value) : nil
        )
    }

    private static func repeatMode(_ text: String?) -> RepeatMode? {
        switch text {
        case "off": .off
        case "all": .all
        case "one": .one
        default: nil
        }
    }

    /// AppleScript returns the persistent ID as hex, the notification as a
    /// signed decimal. Normalise to the notification's form so both agree.
    private func decimalTrackID(_ hex: String) -> String {
        guard let value = UInt64(hex, radix: 16) else { return hex }
        return String(Int64(bitPattern: value))
    }

    override func script(for command: MediaCommand) -> String {
        switch command {
        case .playPause: return #"tell application id "com.apple.Music" to playpause"#
        case .next: return #"tell application id "com.apple.Music" to next track"#
        case .previous: return #"tell application id "com.apple.Music" to previous track"#
        case .toggleShuffle: return #"tell application id "com.apple.Music" to set shuffle enabled to not shuffle enabled"#
        case .cycleRepeat:
            return """
            tell application id "com.apple.Music"
                if song repeat is off then
                    set song repeat to all
                else if song repeat is all then
                    set song repeat to one
                else
                    set song repeat to off
                end if
            end tell
            """
        }
    }

    override func loadArtworkData(for track: NowPlaying) async -> Data? {
        let script = """
        tell application id "com.apple.Music"
            try
                return raw data of artwork 1 of current track
            on error
                return ""
            end try
        end tell
        """
        guard case .success(let descriptor) = await AppleScriptRunner.shared.run(script) else { return nil }
        let data = descriptor.data
        return data.isEmpty ? nil : data
    }
}
