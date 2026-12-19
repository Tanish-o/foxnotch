import Foundation
import Observation

/// One running or paused session: a Pomodoro focus round, a break or a
/// plain countdown. Time is kept as wall-clock dates, so it stays right
/// across app switches, closing the island, sleep and relaunches.
struct FocusSession: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case focus, shortBreak, longBreak, timer

        var title: String {
            switch self {
            case .focus: "Focus"
            case .shortBreak: "Short break"
            case .longBreak: "Long break"
            case .timer: "Timer"
            }
        }

        var isBreak: Bool { self == .shortBreak || self == .longBreak }

        var symbolName: String {
            switch self {
            case .focus: "brain.head.profile"
            case .shortBreak, .longBreak: "cup.and.saucer.fill"
            case .timer: "timer"
            }
        }
    }

    var id = UUID()
    var kind: Kind
    /// Optional text: what the session is for.
    var label: String?
    var duration: TimeInterval
    /// For focus sessions, the round within the Pomodoro cycle (1-based).
    var round: Int = 0
    /// Time counted before the last pause.
    var elapsedBeforePause: TimeInterval = 0
    /// When it last started or resumed; nil while paused.
    var resumedAt: Date?

    var isPaused: Bool { resumedAt == nil }

    func elapsed(at now: Date) -> TimeInterval {
        let running = resumedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0
        return min(duration, elapsedBeforePause + running)
    }

    func remaining(at now: Date) -> TimeInterval { max(0, duration - elapsed(at: now)) }

    /// 0 at the start, 1 when it's over.
    func progress(at now: Date) -> Double { duration > 0 ? elapsed(at: now) / duration : 1 }

    /// When it ends, if it's running.
    var endDate: Date? { resumedAt.map { $0.addingTimeInterval(duration - elapsedBeforePause) } }
}

/// A session that ran to its end.
struct FocusOutcome: Codable, Equatable, Identifiable {
    var id: UUID
    var kind: FocusSession.Kind
    var label: String?
    var duration: TimeInterval
    var round: Int
    var finishedAt: Date
}

/// The Focus timer's state and engine: no ticking. One wall-clock timer
/// fires at the end of a running session (accounting for sleep); views
/// compute the time left themselves while they're on screen.
@MainActor
@Observable
final class FocusTimer {
    struct Config: Equatable {
        var focus: TimeInterval = 25 * 60
        var shortBreak: TimeInterval = 5 * 60
        var longBreak: TimeInterval = 15 * 60
        /// Focus rounds before a long break.
        var rounds = 4
        /// Start the suggested next session by itself when one ends.
        var autoContinue = false
    }

    private(set) var session: FocusSession?
    /// The last session that ran to its end (for "what's next").
    private(set) var lastFinished: FocusOutcome?
    /// Finished just now: the island shows its completion state for
    /// `celebrationTime`.
    private(set) var justFinished: FocusOutcome?
    /// Focus rounds completed in the current cycle (reset by a long break).
    private(set) var completedRounds = 0
    /// The label typed for the next session.
    var draftLabel = "" { didSet { save() } }
    /// The custom countdown's length, in minutes.
    var customMinutes = 10 { didSet { save() } }

    /// Called when a session runs to its end; `isLive` is false for one
    /// that ended long ago while FOXNOTCH wasn't running (no banner then).
    @ObservationIgnored var onFinish: ((FocusOutcome, _ isLive: Bool) -> Void)?
    @ObservationIgnored var onStart: ((FocusSession) -> Void)?
    @ObservationIgnored var config: () -> Config

    static let celebrationTime: TimeInterval = 10
    /// An end older than this (FOXNOTCH wasn't running) is recorded quietly.
    static let liveLimit: TimeInterval = 60
    static let minutesRange = 1...240

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let storageKey: String
    @ObservationIgnored private var endTimer: DispatchSourceTimer?
    @ObservationIgnored private var celebrationTask: Task<Void, Never>?
    @ObservationIgnored private var isLoading = false

    init(defaults: UserDefaults = .standard, storageKey: String = "focusTimer.state", config: @escaping () -> Config = { Config() }) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.config = config
        load()
    }

    // MARK: Actions

    func duration(of kind: FocusSession.Kind) -> TimeInterval {
        let config = config()
        switch kind {
        case .focus: return config.focus
        case .shortBreak: return config.shortBreak
        case .longBreak: return config.longBreak
        case .timer: return TimeInterval(customMinutes * 60)
        }
    }

    /// What to start next: a break after focus (long after the last round
    /// of the cycle), focus after a break.
    var nextKind: FocusSession.Kind {
        guard let last = lastFinished, last.kind == .focus else { return .focus }
        let rounds = max(1, config().rounds)
        return completedRounds > 0 && completedRounds % rounds == 0 ? .longBreak : .shortBreak
    }

    /// The focus round the next focus session would be (1...rounds).
    var nextRound: Int { completedRounds % max(1, config().rounds) + 1 }

    func start(_ kind: FocusSession.Kind, label: String? = nil, now: Date = Date()) {
        let text = (label ?? draftLabel).trimmingCharacters(in: .whitespacesAndNewlines)
        session = FocusSession(
            kind: kind,
            label: text.isEmpty ? nil : String(text.prefix(60)),
            duration: max(1, duration(of: kind)),
            round: kind == .focus ? nextRound : 0,
            resumedAt: now
        )
        justFinished = nil
        celebrationTask?.cancel()
        save()
        scheduleEnd()
        if let session { onStart?(session) }
    }

    func pause(now: Date = Date()) {
        guard var current = session, !current.isPaused else { return }
        current.elapsedBeforePause = current.elapsed(at: now)
        current.resumedAt = nil
        session = current
        save()
        scheduleEnd()
    }

    func resume(now: Date = Date()) {
        guard var current = session, current.isPaused else { return }
        current.resumedAt = now
        session = current
        save()
        scheduleEnd()
    }

    func togglePause(now: Date = Date()) {
        if session?.isPaused == true { resume(now: now) } else { pause(now: now) }
    }

    /// Back to the full length, running.
    func restart(now: Date = Date()) {
        guard var current = session else { return }
        current.elapsedBeforePause = 0
        current.resumedAt = now
        session = current
        save()
        scheduleEnd()
    }

    /// Ends the session without counting it.
    func stop() {
        session = nil
        save()
        scheduleEnd()
    }

    /// Ends a running break early (the full-screen break's End Break):
    /// counted as over, so the cycle moves on (a long break starts a new
    /// cycle), without the end banner or an automatic next session.
    func endBreakEarly(now: Date = Date()) {
        guard let ended = session, ended.kind.isBreak else { return }
        if ended.kind == .longBreak { completedRounds = 0 }
        session = nil
        lastFinished = FocusOutcome(id: ended.id, kind: ended.kind, label: ended.label,
                                    duration: ended.elapsed(at: now), round: ended.round, finishedAt: now)
        save()
        scheduleEnd()
    }

    /// Renames the running session.
    func setLabel(_ text: String) {
        guard var current = session else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        current.label = trimmed.isEmpty ? nil : String(trimmed.prefix(60))
        guard current != session else { return }
        session = current
        save()
    }

    /// Starts the Pomodoro cycle over.
    func resetCycle() {
        completedRounds = 0
        lastFinished = nil
        save()
    }

    /// Ends the session if its time is up (also called after a wake).
    func checkDue(now: Date = Date()) {
        guard let current = session, !current.isPaused, current.remaining(at: now) < 0.5 else { return }
        finish(current, at: current.endDate ?? now, now: now)
    }

    /// Stops the end timer (feature switched off); the state is kept.
    func suspend() {
        endTimer?.cancel()
        endTimer = nil
    }

    /// Resumes after `suspend` (or at launch).
    func wake(now: Date = Date()) {
        checkDue(now: now)
        scheduleEnd()
    }

    // MARK: Engine

    private func finish(_ ended: FocusSession, at end: Date, now: Date) {
        let outcome = FocusOutcome(id: ended.id, kind: ended.kind, label: ended.label, duration: ended.duration,
                                   round: ended.round, finishedAt: end)
        switch ended.kind {
        case .focus: completedRounds += 1
        case .longBreak: completedRounds = 0
        case .shortBreak, .timer: break
        }
        session = nil
        lastFinished = outcome
        let isLive = now.timeIntervalSince(end) < Self.liveLimit
        save()
        scheduleEnd()
        onFinish?(outcome, isLive)
        if isLive, ended.kind != .timer, config().autoContinue {
            start(nextKind, label: ended.kind == .focus ? "" : ended.label, now: now)
        }
        // After any automatic start, which clears it.
        if isLive { celebrate(outcome) }
    }

    /// Shows the completion state for `celebrationTime`.
    private func celebrate(_ outcome: FocusOutcome) {
        justFinished = outcome
        celebrationTask?.cancel()
        celebrationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.celebrationTime))
            guard let self, !Task.isCancelled, self.justFinished?.id == outcome.id else { return }
            self.justFinished = nil
        }
    }

    private func scheduleEnd() {
        endTimer?.cancel()
        endTimer = nil
        guard let current = session, !current.isPaused, let end = current.endDate else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        // Wall-clock deadline: still right after the Mac sleeps.
        timer.schedule(wallDeadline: .now() + max(0, end.timeIntervalSinceNow), leeway: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.checkDue() }
        }
        timer.resume()
        endTimer = timer
    }

    // MARK: Persistence

    private struct Stored: Codable {
        var session: FocusSession?
        var lastFinished: FocusOutcome?
        var completedRounds: Int
        var draftLabel: String
        var customMinutes: Int
    }

    private func save() {
        guard !isLoading else { return }
        let stored = Stored(session: session, lastFinished: lastFinished, completedRounds: completedRounds,
                            draftLabel: draftLabel, customMinutes: customMinutes)
        if let data = try? JSONEncoder().encode(stored) {
            defaults.set(data, forKey: storageKey)
        }
    }

    private func load() {
        isLoading = true
        defer { isLoading = false }
        guard let data = defaults.data(forKey: storageKey),
              let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return }
        session = stored.session
        lastFinished = stored.lastFinished
        completedRounds = max(0, stored.completedRounds)
        draftLabel = stored.draftLabel
        customMinutes = min(max(stored.customMinutes, Self.minutesRange.lowerBound), Self.minutesRange.upperBound)
    }
}

/// How times are written.
enum FocusFormat {
    /// "24:13", or "1:05:00" past an hour.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        let hours = total / 3600, minutes = total / 60 % 60, secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%02d:%02d", minutes, secs)
    }

    /// "25 min", "1 h 30 min".
    static func minutes(_ seconds: TimeInterval) -> String {
        let total = Int((seconds / 60).rounded())
        if total < 60 { return "\(total) min" }
        return total % 60 == 0 ? "\(total / 60) h" : "\(total / 60) h \(total % 60) min"
    }
}
