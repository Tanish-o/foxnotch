import AppKit
import SwiftUI
import UserNotifications

extension FeatureID {
    static let focus = FeatureID("focus")
}

/// Focus: Pomodoro focus sessions, short and long breaks, and plain
/// countdown timers, with optional labels.
///
/// Collapsed, a running session sits beside the notch like music: a small
/// progress ring on the left, the time left on the right. Opened: the time,
/// the label and pause / restart / stop, or presets to start one. When a
/// session ends: a banner, the ring's completion state, an optional sound
/// and macOS notification, and the fox's reaction.
///
/// Light on energy: no ticking in the model (one wall-clock timer fires at
/// the end); the views update once a second only while on screen.
@MainActor
final class FocusFeature: IslandFeature {
    let id = FeatureID.focus
    let title = "Focus"
    let symbolName = "timer"
    let summary = "Pomodoro focus sessions, breaks and countdown timers, with the time left beside the notch."
    let expandedContentHeight: CGFloat = 150

    /// What the fox hears (wired in `AppDelegate`).
    enum Moment {
        case finished(FocusOutcome)
    }

    let timer: FocusTimer
    var onMoment: ((Moment) -> Void)?

    private let settings: AppSettings
    private let activities: ActivityManager
    private var isActive = false
    private var wakeObserver: NSObjectProtocol?
    private lazy var breakOverlay: FocusBreakOverlay = {
        let overlay = FocusBreakOverlay(timer: timer) { [settings] in settings.focusBreakStyle }
        overlay.onEndBreak = { [weak self] in
            self?.timer.endBreakEarly()
            self?.breakOverlay.hide()
        }
        return overlay
    }()
    private let distractions = FocusGuard()
    private var countdownTask: Task<Void, Never>?

    /// A focus session is running (not paused).
    var isFocusing: Bool {
        guard isActive, let session = timer.session else { return false }
        return session.kind == .focus && !session.isPaused
    }

    init(settings: AppSettings, activities: ActivityManager) {
        self.settings = settings
        self.activities = activities
        timer = FocusTimer { [settings] in
            let profile = settings.focusProfile
            return FocusTimer.Config(
                focus: TimeInterval(max(1, profile.focusMinutes) * 60),
                shortBreak: TimeInterval(max(1, profile.shortBreakMinutes) * 60),
                longBreak: TimeInterval(max(1, profile.longBreakMinutes) * 60),
                rounds: max(1, profile.rounds),
                autoContinue: profile.autoContinue
            )
        }
        distractions.onNotice = { [weak self] title, subtitle in self?.notice(title, subtitle) }
        timer.onFinish = { [weak self] outcome, isLive in self?.finished(outcome, isLive: isLive) }
        observeChanges({ [timer] in LiveKey(timer: timer) }) { [weak self] _ in self?.updateLive() }
        observeChanges({ [weak self] in self?.wantsBreakScreen ?? false }) { [weak self] _ in self?.updateBreakScreen() }
        observeChanges({ [weak self] in self?.guardedSession }) { [weak self] _ in self?.updateDistractions() }
        observeChanges({ [weak self] in self?.countdownKey }) { [weak self] _ in self?.updateCountdownSound() }
    }

    func activate(host: IslandHost) {
        isActive = true
        timer.wake()
        // Wall-clock timers already account for sleep; this catches an end
        // that passed while the Mac slept, at once.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.timer.checkDue() }
        }
        updateLive()
        updateBreakScreen()
        updateDistractions()
        updateCountdownSound()
    }

    func deactivate() {
        isActive = false
        timer.suspend()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        activities.setLive(nil, for: id)
        breakOverlay.hide(animated: false)
        distractions.release(sessionEnded: false)
        countdownTask?.cancel()
    }

    func makeExpandedView() -> AnyView {
        AnyView(FocusExpandedView(timer: timer, settings: settings))
    }

    // MARK: Live activity

    /// What the collapsed island depends on (not the seconds: the views
    /// count those themselves).
    private struct LiveKey: Equatable {
        var session: UUID?
        var paused = false
        var label: String?
        var finished: UUID?

        @MainActor init(timer: FocusTimer) {
            session = timer.session?.id
            paused = timer.session?.isPaused ?? false
            label = timer.session?.label
            finished = timer.justFinished?.id
        }
    }

    private func updateLive() {
        guard isActive else { return }
        let state: ActivityState
        let subtitle: String
        var expires: Date?
        if let session = timer.session {
            state = session.isPaused ? .paused : .active
            let time = session.isPaused
                ? "Paused · \(FocusFormat.clock(session.remaining(at: Date()))) left"
                : "ends \(session.endDate?.formatted(date: .omitted, time: .shortened) ?? "")"
            subtitle = [session.kind.title, time, session.label].compactMap { $0 }.joined(separator: " · ")
        } else if let done = timer.justFinished {
            state = .completed
            subtitle = [FocusText.finishedTitle(done.kind), done.label].compactMap { $0 }.joined(separator: " · ")
            expires = done.finishedAt.addingTimeInterval(FocusTimer.celebrationTime)
        } else {
            activities.setLive(nil, for: id)
            return
        }
        activities.setLive(LiveActivity(
            priority: ActivityPriority.focus,
            leadingWidth: 44,
            trailingWidth: 44,
            leading: AnyView(FocusCompactLeading(timer: timer)),
            trailing: AnyView(FocusCompactTrailing(timer: timer)),
            indicator: .focus,
            category: .interactive,
            state: state,
            subtitle: subtitle,
            isDismissible: true,
            expiresAt: expires
        ), for: id)
    }

    // MARK: Full-screen break

    /// A short or long break is running and the full-screen break is on.
    private var wantsBreakScreen: Bool {
        guard settings.focusProfile.breakScreen, let session = timer.session else { return false }
        return session.kind.isBreak && !session.isPaused
    }

    /// Shows or hides the break screens. A break that ran to its end keeps
    /// them for a moment ("Break's over", from `finished`), then they fade.
    private func updateBreakScreen() {
        guard isActive else { return }
        if wantsBreakScreen {
            breakOverlay.show()
        } else if !breakOverlay.isFinishing {
            breakOverlay.hide()
        }
    }

    // MARK: Distraction control

    /// The focus session distraction control applies to, if any (paused
    /// included: the session isn't over).
    private var guardedSession: UUID? {
        guard settings.focusDistractionControl, let session = timer.session, session.kind == .focus else { return nil }
        return session.id
    }

    private func updateDistractions() {
        guard isActive else { return }
        if let id = guardedSession, let session = timer.session {
            // Started in the last few seconds: a new session, not a relaunch.
            distractions.engage(session: id, profile: settings.focusProfile,
                                isNewStart: session.elapsed(at: Date()) < 5)
        } else {
            distractions.release()
        }
    }

    private func notice(_ title: String, _ subtitle: String?) {
        guard isActive else { return }
        activities.flash(ActivityHighlight(
            feature: id,
            key: "focus.guard",
            priority: ActivityPriority.focusFinished,
            symbol: "moon.fill",
            title: title,
            subtitle: subtitle,
            tone: .normal,
            duration: 3,
            notice: .focus
        ))
    }

    // MARK: Countdown sound

    private struct CountdownKey: Equatable {
        var session: UUID
        var end: Date
    }

    /// The running session's end, when the countdown ticks are on.
    private var countdownKey: CountdownKey? {
        guard settings.focusCountdownSound, let session = timer.session, let end = session.endDate else { return nil }
        return CountdownKey(session: session.id, end: end)
    }

    /// One sleep until three seconds before the end, then a soft tick a
    /// second (no polling); cancelled by pause, stop or a new session.
    private func updateCountdownSound() {
        countdownTask?.cancel()
        countdownTask = nil
        guard isActive, let key = countdownKey else { return }
        countdownTask = Task { @MainActor [weak self] in
            for second in [3.0, 2.0, 1.0] {
                let wait = key.end.timeIntervalSinceNow - second
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled, let self, self.timer.session?.id == key.session else { return }
                if wait > -0.5 { NSSound(named: "Tink")?.play() }
            }
        }
    }

    // MARK: Session ends

    private func finished(_ outcome: FocusOutcome, isLive: Bool) {
        guard isLive, isActive else { return }
        if outcome.kind.isBreak { breakOverlay.finish() }
        let next = timer.session == nil ? timer.nextKind : nil
        activities.flash(ActivityHighlight(
            feature: id,
            key: "focus.end",
            priority: ActivityPriority.focusFinished,
            symbol: outcome.kind == .focus ? "checkmark.seal.fill" : outcome.kind.isBreak ? "brain.head.profile" : "timer",
            title: FocusText.finishedTitle(outcome.kind),
            subtitle: outcome.label ?? next.map { "Next: \($0.title.lowercased()), \(FocusFormat.minutes(timer.duration(of: $0)))" },
            trailing: FocusFormat.minutes(outcome.duration),
            tone: outcome.kind == .focus ? .positive : .normal,
            duration: 5,
            notice: .focus
        ))
        if settings.focusSound {
            NSSound(named: outcome.kind.isBreak ? "Hero" : "Glass")?.play()
        }
        if settings.focusSystemNotifications, settings.isNoticeEnabled(.focus) {
            FocusNotifier.post(outcome)
        }
        onMoment?(.finished(outcome))
    }
}

enum FocusText {
    static func finishedTitle(_ kind: FocusSession.Kind) -> String {
        switch kind {
        case .focus: "Focus session done"
        case .shortBreak, .longBreak: "Break's over"
        case .timer: "Time's up"
        }
    }
}

/// Optional macOS notification when a session ends (Settings › Activities,
/// off by default). FOXNOTCH posts only its own notification; it never
/// reads other apps' notifications (D8).
@MainActor
enum FocusNotifier {
    static func requestAuthorization(completion: @escaping @MainActor (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            Task { @MainActor in completion(granted) }
        }
    }

    static func post(_ outcome: FocusOutcome) {
        let content = UNMutableNotificationContent()
        content.title = FocusText.finishedTitle(outcome.kind)
        content.body = outcome.label ?? "\(outcome.kind.title), \(FocusFormat.minutes(outcome.duration))."
        content.threadIdentifier = "focus"
        let request = UNNotificationRequest(identifier: "focus.\(outcome.id.uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                Log.app.error("Focus: notification not posted: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
