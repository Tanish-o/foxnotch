import Foundation
import Observation

/// Follows matches and keeps their scores current, as cheaply as possible:
///
/// - The match list is fetched only when the user asks (Browse).
/// - Only followed matches are refreshed, and only while one is in play
///   (every `refreshInterval`), or at most every 15 minutes while a followed
///   match hasn't started yet. Nothing polls when no followed match needs it.
/// - Nothing polls while the Mac is offline; it resumes when the connection
///   returns.
/// - A score older than two refresh intervals is marked stale and never
///   presented as live.
@MainActor
@Observable
final class LiveSportsService {
    enum BrowseState: Equatable {
        case idle, loading, loaded(Date), failed(String)
    }

    /// Followed matches, in the order they were followed.
    private(set) var followed: [SportsMatch] = []
    /// Last list of current matches (Browse).
    private(set) var browse: [SportsMatch] = []
    private(set) var browseState: BrowseState = .idle
    /// Last successful update per followed match.
    private(set) var lastUpdated: [String: Date] = [:]
    /// Last error per sport, cleared on success.
    private(set) var errors: [Sport: String] = [:]
    var pinnedID: String? { didSet { defaults.set(pinnedID, forKey: Self.pinnedKey) } }
    var selectedID: String?
    /// Ticks every 30 s while something is followed, so "updated … ago" and
    /// staleness stay current without per-view timers.
    private(set) var now = Date()

    @ObservationIgnored var refreshInterval: () -> TimeInterval = { 180 }
    /// Called with the previous and new state of a followed match.
    @ObservationIgnored var onUpdate: ((SportsMatch, SportsMatch) -> Void)?

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var isPolling = false

    static let maxFollowed = 6
    private static let followedKey = "sports.followedMatches"
    private static let pinnedKey = "sports.pinnedMatch"
    private static let upcomingCheck: TimeInterval = 15 * 60
    private static let keepFinished: TimeInterval = 6 * 3600

    init() {
        if let data = defaults.data(forKey: Self.followedKey),
           let saved = try? JSONDecoder().decode([SportsMatch].self, from: data) {
            followed = saved
        }
        pinnedID = defaults.string(forKey: Self.pinnedKey)
        observeChanges({ Connectivity.shared.isOnline }) { [weak self] online in
            guard let self, self.running, online else { return }
            self.schedulePoll(after: 1)
        }
        observeChanges({ SecretStore.shared.configured }) { [weak self] _ in
            guard let self, self.running else { return }
            self.browse = self.browse.filter { self.hasKey($0.sport) }
            self.schedulePoll(after: 1)
        }
    }

    // MARK: Lifecycle

    func start() {
        guard !running else { return }
        running = true
        Connectivity.shared.start()
        startClock()
        schedulePoll(after: 0.5)
    }

    func stop() {
        running = false
        pollTask?.cancel()
        pollTask = nil
        CoarseClock.shared.cancel(Self.clockKey)
    }

    // MARK: Following

    func hasKey(_ sport: Sport) -> Bool { SecretStore.shared.isSet(sport.keyAccount) }
    var configuredSports: [Sport] { Sport.allCases.filter(hasKey) }

    func isFollowed(_ id: String) -> Bool { followed.contains { $0.id == id } }

    func toggleFollow(_ match: SportsMatch) {
        if let index = followed.firstIndex(where: { $0.id == match.id }) {
            followed.remove(at: index)
            lastUpdated[match.id] = nil
            if pinnedID == match.id { pinnedID = nil }
            if selectedID == match.id { selectedID = followed.first?.id }
        } else {
            guard followed.count < Self.maxFollowed else { return }
            followed.append(match)
            // Data from the list counts as fresh as of when the list loaded.
            if case .loaded(let date) = browseState { lastUpdated[match.id] = date }
            selectedID = match.id
        }
        save()
        schedulePoll(after: 1)
    }

    func togglePin(_ id: String) {
        pinnedID = pinnedID == id ? nil : id
    }

    var selectedMatch: SportsMatch? {
        followed.first { $0.id == selectedID } ?? followed.first { $0.id == pinnedID } ?? followed.first
    }

    /// The match shown around the notch: the pinned one if it's in play,
    /// otherwise the first followed match in play.
    var compactMatch: SportsMatch? {
        if let pinned = followed.first(where: { $0.id == pinnedID }), pinned.phase.isInPlay { return pinned }
        return followed.first { $0.phase.isInPlay }
    }

    /// In play, but the last update is too old (or the Mac is offline) to
    /// call it live.
    func isStale(_ match: SportsMatch) -> Bool {
        guard match.phase.isInPlay else { return false }
        guard Connectivity.shared.isOnline, let last = lastUpdated[match.id] else { return true }
        return now.timeIntervalSince(last) > refreshInterval() * 2 + 30
    }

    // MARK: Browse (on demand only)

    func loadBrowse() {
        guard browseState != .loading else { return }
        let sports = configuredSports
        guard !sports.isEmpty else { return }
        guard Connectivity.shared.isOnline else {
            browseState = .failed(APIError.offline.localizedDescription)
            return
        }
        browseState = .loading
        Task { @MainActor [weak self] in
            var all: [SportsMatch] = []
            var failure: String?
            for sport in sports {
                guard let key = SecretStore.shared.value(for: sport.keyAccount) else { continue }
                do {
                    all += try await SportsProviders.make(sport).currentMatches(key: key)
                    self?.errors[sport] = nil
                } catch {
                    let message = (error as? LocalizedError)?.errorDescription ?? "Request failed"
                    self?.errors[sport] = message
                    failure = "\(sport.title): \(message)"
                }
            }
            guard let self else { return }
            self.browse = all.sorted { ($0.phase.isInPlay ? 0 : 1, $0.sport.rawValue) < ($1.phase.isInPlay ? 0 : 1, $1.sport.rawValue) }
            self.browseState = all.isEmpty && failure != nil ? .failed(failure!) : .loaded(Date())
        }
    }

    // MARK: Polling

    /// When the next refresh is due, or nil if nothing needs one.
    private func nextDelay() -> TimeInterval? {
        let watched = followed.filter { hasKey($0.sport) }
        if watched.contains(where: { $0.phase.isInPlay }) {
            // Half as often in Low Power Mode (each poll wakes the network).
            return max(30, refreshInterval()) * EnergyMonitor.shared.intervalScale
        }
        let upcoming = watched.filter { $0.phase == .scheduled }
        guard !upcoming.isEmpty else { return nil }
        let soonest = upcoming.compactMap(\.startDate).min()
        if let soonest {
            // Check just after the scheduled start, but at least every 15 min.
            return min(Self.upcomingCheck, max(60, soonest.timeIntervalSinceNow + 60))
        }
        return Self.upcomingCheck
    }

    private func schedulePoll(after delay: TimeInterval) {
        pollTask?.cancel()
        guard running else { return }
        pollTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(delay / 10))
            guard let self, !Task.isCancelled else { return }
            await self.pollOnce()
            guard !Task.isCancelled, let next = self.nextDelay() else { return }
            self.schedulePoll(after: next)
        }
    }

    private func pollOnce() async {
        pruneFinished()
        guard Connectivity.shared.isOnline, !isPolling else { return }
        let due = followed.filter { hasKey($0.sport) && ($0.phase.isInPlay || $0.phase == .scheduled) }
        guard !due.isEmpty else { return }
        isPolling = true
        defer { isPolling = false }
        for sport in Set(due.map(\.sport)) {
            guard let key = SecretStore.shared.value(for: sport.keyAccount) else { continue }
            let ids = due.filter { $0.sport == sport }.map(\.providerID)
            do {
                let fresh = try await SportsProviders.make(sport).refresh(ids: ids, key: key)
                errors[sport] = nil
                merge(fresh)
            } catch {
                errors[sport] = (error as? LocalizedError)?.errorDescription ?? "Request failed"
            }
        }
    }

    private func merge(_ fresh: [SportsMatch]) {
        let stamp = Date()
        now = stamp
        for match in fresh {
            guard let index = followed.firstIndex(where: { $0.id == match.id }) else { continue }
            let previous = followed[index]
            let wasFresh = lastUpdated[previous.id] != nil && (!isStale(previous) || previous.phase == .scheduled)
            followed[index] = match
            lastUpdated[match.id] = stamp
            // Only report changes seen between two fresh readings; after a
            // gap (offline, restart) the next reading is just the new state.
            if wasFresh, previous != match {
                onUpdate?(previous, match)
            }
        }
        save()
    }

    private func pruneFinished() {
        let before = followed.count
        followed.removeAll { match in
            guard match.phase == .finished || match.phase == .interrupted else { return false }
            let reference = lastUpdated[match.id] ?? match.startDate ?? .distantPast
            return Date().timeIntervalSince(reference) > Self.keepFinished
        }
        if followed.count != before { save() }
    }

    private static let clockKey = "live-sports.clock"

    /// On the shared background clock (one timer for all slow checks).
    private func startClock() {
        CoarseClock.shared.schedule(Self.clockKey, every: 30) { [weak self] in
            guard let self, self.followed.contains(where: { $0.phase.isInPlay }) else { return }
            self.now = Date()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(followed) {
            defaults.set(data, forKey: Self.followedKey)
        }
    }
}
