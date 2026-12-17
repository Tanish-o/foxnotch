import Foundation

/// When to ask Claude Code for live limits (`ClaudeUsageClient`), and what
/// to say when it can't answer.
///
/// - At most once every 90 seconds, however often refreshes come (agent
///   hook events trigger them); a recent answer is reused meanwhile.
/// - After a failure: 5 minutes, doubling up to 30.
/// - Signed out, or a Claude Code without the control protocol: 30 minutes.
/// - Off in Settings › AI Agents: never.
final class ClaudeLiveLimits: @unchecked Sendable {
    static let shared = ClaudeLiveLimits()

    enum Outcome: Sendable {
        case report(ClaudeUsageClient.Report)
        /// A short, user-facing note on why there are no live limits.
        case failed(String)
        /// Off, or waiting for the next attempt with nothing to reuse.
        case skipped
    }

    static let settingsKey = "aiClaudeLiveLimits"
    static let minimumGap: TimeInterval = 90
    static let reuseFor: TimeInterval = 10 * 60

    private let lock = NSLock()
    private var nextAttempt = Date.distantPast
    private var consecutiveFailures = 0
    private var inFlight = false
    private var lastReport: ClaudeUsageClient.Report?
    private var lastNote: String?
    private var online = true

    /// Set by the usage service before each refresh.
    var isOnline: Bool {
        get { lock.lock(); defer { lock.unlock() }; return online }
        set { lock.lock(); online = newValue; lock.unlock() }
    }

    var isEnabled: Bool {
        UserDefaults.standard.object(forKey: Self.settingsKey) as? Bool ?? true
    }

    private var workingDirectory: URL {
        AppIdentity.supportDirectory.appending(path: "agent-usage/claude-probe", directoryHint: .isDirectory)
    }

    func read(executable: URL) async -> Outcome {
        guard isEnabled else { return .skipped }
        let now = Date()
        lock.lock()
        if inFlight || now < nextAttempt || !online {
            let reuse: Outcome
            if let report = lastReport, now.timeIntervalSince(report.observedAt) < Self.reuseFor {
                reuse = .report(report)
            } else if let note = lastNote {
                reuse = .failed(note)
            } else {
                reuse = .skipped
            }
            lock.unlock()
            return reuse
        }
        inFlight = true
        lock.unlock()

        let environment = AIAuthenticationStatusService.environment
        let directory = workingDirectory
        let result: Result<ClaudeUsageClient.Report, Error> = await Task.detached(priority: .utility) {
            Result { try ClaudeUsageClient.read(executable: executable, environment: environment, workingDirectory: directory) }
        }.value

        lock.lock()
        defer { lock.unlock() }
        inFlight = false
        switch result {
        case .success(let report):
            consecutiveFailures = 0
            nextAttempt = Date().addingTimeInterval(Self.minimumGap)
            lastReport = report
            lastNote = nil
            Log.app.info("Claude live limits: \(report.windows.count) window(s), available \(report.available)")
            return .report(report)
        case .failure(let error):
            let failure = error as? ClaudeUsageClient.Failure ?? .failed("")
            let note: String
            switch failure {
            case .outdated:
                nextAttempt = Date().addingTimeInterval(30 * 60)
                note = "Update Claude Code to see live limits."
            case .signedOut:
                nextAttempt = Date().addingTimeInterval(30 * 60)
                note = "Sign in to Claude Code (run claude, then /login) to see live limits."
            case .couldNotStart:
                nextAttempt = Date().addingTimeInterval(30 * 60)
                note = "Claude Code couldn't be started."
            case .timedOut, .failed:
                consecutiveFailures += 1
                let minutes = min(30, 5 * (1 << min(consecutiveFailures - 1, 3)))
                nextAttempt = Date().addingTimeInterval(TimeInterval(minutes * 60))
                note = "Claude Code didn't report limits; trying again in \(minutes) min."
            }
            lastNote = note
            Log.app.info("Claude live limits unavailable: \(note, privacy: .public)")
            if let report = lastReport, Date().timeIntervalSince(report.observedAt) < Self.reuseFor {
                return .report(report)
            }
            return .failed(note)
        }
    }

    /// Settings changed or the user pressed Check again: ask on the next
    /// refresh.
    func retrySoon() {
        lock.lock()
        nextAttempt = .distantPast
        consecutiveFailures = 0
        lock.unlock()
    }
}
