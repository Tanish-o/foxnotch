import AppKit
import ImageIO

/// One app FOXNOTCH can read media from. Add support for another player by
/// writing a new source and listing it in `MediaController.defaultSources`.
@MainActor
protocol MediaSource: AnyObject {
    var bundleID: String { get }
    var appName: String { get }
    /// True after the user declined Automation: track info may still work,
    /// but artwork and controls do not.
    var isAutomationDenied: Bool { get }
    /// Called with the latest state, or `nil` when nothing is loaded.
    var onChange: ((NowPlaying?) -> Void)? { get set }

    func start()
    func stop()
    func send(_ command: MediaCommand)
}

/// Shared behaviour for players that post a distributed notification on every
/// change and accept AppleScript commands (Apple Music, Spotify).
///
/// Distributed notifications deliver title, artist and play state with no
/// permission and no polling. AppleScript, which needs Automation
/// permission, adds playback position, artwork and controls.
@MainActor
class ScriptablePlayerSource: MediaSource {
    let bundleID: String
    let appName: String
    private let notificationName: String

    var onChange: ((NowPlaying?) -> Void)?
    private(set) var isAutomationDenied = false

    private var current: NowPlaying?
    private var artworkCache: [String: NSImage] = [:]
    private var artworkInFlight: String?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var refreshTask: Task<Void, Never>?

    init(bundleID: String, appName: String, notificationName: String) {
        self.bundleID = bundleID
        self.appName = appName
        self.notificationName = notificationName
    }

    // MARK: Subclass hooks

    /// Parses the distributed notification. Return `nil` for "stopped".
    func parse(notification info: [AnyHashable: Any]) -> NowPlaying? { nil }
    /// AppleScript returning the full state as a list, or {"stopped"}.
    var stateScript: String { "" }
    /// Parses `stateScript`'s result. Return `nil` for "stopped".
    func parse(script result: NSAppleEventDescriptor) -> NowPlaying? { nil }
    func script(for command: MediaCommand) -> String { "" }
    /// Loads the current track's artwork as encoded image data. It is
    /// decoded and downscaled off the main thread by `ArtworkDecoder`.
    func loadArtworkData(for track: NowPlaying) async -> Data? { nil }

    // MARK: Lifecycle

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    func start() {
        let distributed = DistributedNotificationCenter.default()
        let token = distributed.addObserver(forName: Notification.Name(notificationName), object: nil, queue: .main) { [weak self] note in
            let info = note.userInfo
            MainActor.assumeIsolated { self?.handleNotification(info) }
        }
        observers.append((distributed, token))

        let workspace = NSWorkspace.shared.notificationCenter
        let quit = workspace.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundle = app?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let self, bundle == self.bundleID else { return }
                self.publish(nil)
            }
        }
        observers.append((workspace, quit))

        if isRunning { refresh() }
    }

    func stop() {
        observers.forEach { $0.0.removeObserver($0.1) }
        observers.removeAll()
        refreshTask?.cancel()
        current = nil
    }

    func send(_ command: MediaCommand) {
        // Never launch the app just to send it a command.
        guard isRunning else { return }
        let source = script(for: command)
        Task { [weak self] in
            let result = await AppleScriptRunner.shared.run(source)
            guard let self else { return }
            if case .failure(let error) = result {
                self.handle(error)
            }
            // The player posts a notification too; refreshing makes the
            // position update immediately.
            try? await Task.sleep(for: .milliseconds(250))
            self.refresh()
        }
    }

    // MARK: Updates

    private func handleNotification(_ info: [AnyHashable: Any]?) {
        guard let info, var state = parse(notification: info) else {
            publish(nil)
            return
        }
        // Keep what the notification lacks: shuffle and repeat always (they
        // belong to the player, not the track), position and artwork for the
        // same track.
        state.shuffle = state.shuffle ?? current?.shuffle
        state.repeatMode = state.repeatMode ?? current?.repeatMode
        if let current, current.trackID == state.trackID {
            state.tempoBPM = state.tempoBPM ?? current.tempoBPM
            state.artwork = current.artwork
            state.artworkURL = state.artworkURL ?? current.artworkURL
            if state.elapsed == nil, let elapsed = current.elapsed(at: .now) {
                state.elapsed = elapsed
                state.elapsedAt = .now
            }
            if state.isPlaying == current.isPlaying { state.updatedAt = current.updatedAt }
        }
        publish(state)
        refresh()
    }

    /// Reads the full state over AppleScript.
    func refresh() {
        guard isRunning else {
            publish(nil)
            return
        }
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self else { return }
            let result = await AppleScriptRunner.shared.run(self.stateScript)
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let descriptor):
                self.isAutomationDenied = false
                guard var state = self.parse(script: descriptor) else {
                    self.publish(nil)
                    return
                }
                if let current = self.current, current.trackID == state.trackID {
                    state.artwork = current.artwork
                    if state.isPlaying == current.isPlaying { state.updatedAt = current.updatedAt }
                }
                self.publish(state)
                self.fetchArtworkIfNeeded(for: state)
            case .failure(let error):
                self.handle(error)
            }
        }
    }

    private func handle(_ error: AppleScriptError) {
        switch error {
        case .notAuthorized:
            if !isAutomationDenied {
                Log.music.notice("Automation not allowed for \(self.appName, privacy: .public)")
            }
            isAutomationDenied = true
            // Re-publish so the UI can show the permission hint.
            onChange?(current)
        case .failed(let code, let message):
            Log.music.error("\(self.appName, privacy: .public) script failed (\(code)): \(message, privacy: .public)")
        }
    }

    private func fetchArtworkIfNeeded(for state: NowPlaying) {
        guard state.artwork == nil else { return }
        if let cached = artworkCache[state.trackID] {
            var updated = state
            updated.artwork = cached
            publish(updated)
            return
        }
        guard artworkInFlight != state.trackID else { return }
        artworkInFlight = state.trackID
        Task { [weak self] in
            guard let self else { return }
            let data = await self.loadArtworkData(for: state)
            let image = await ArtworkDecoder.image(from: data)
            self.artworkInFlight = nil
            guard let image else { return }
            if self.artworkCache.count > 20 { self.artworkCache.removeAll() }
            self.artworkCache[state.trackID] = image
            if var current = self.current, current.trackID == state.trackID {
                current.artwork = image
                self.publish(current)
            }
        }
    }

    private func publish(_ state: NowPlaying?) {
        guard state != current else { return }
        current = state
        onChange?(state)
    }
}

extension NowPlaying {
    /// Reads `key` from a notification payload as seconds, given in milliseconds.
    static func seconds(fromMilliseconds value: Any?) -> TimeInterval? {
        guard let number = value as? NSNumber, number.doubleValue > 0 else { return nil }
        return number.doubleValue / 1000
    }
}

/// Decodes artwork off the main thread and downsizes it to what the island
/// draws (at most 104 pt at 2x, plus headroom). Full-size covers (640 px
/// from Spotify, often 1000+ px from Apple Music) would otherwise be decoded
/// on the main thread and redrawn at full size during every animation frame.
enum ArtworkDecoder {
    static let maxPixelSize = 320

    static func image(from data: Data?) async -> NSImage? {
        guard let data, !data.isEmpty else { return nil }
        let cgImage: CGImage? = await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }.value
        guard let cgImage else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width / 2, height: cgImage.height / 2))
    }
}
