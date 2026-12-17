import Foundation

/// When the welcome (first-launch onboarding) appears.
///
/// It is for new installs only: anyone who already ran FOXNOTCH (the
/// `hasLaunchedBefore` flag set by every earlier version) is never sent
/// through it, and nothing they set is changed. A first launch that quit
/// before finishing or skipping sees it again next time. Finishing or
/// skipping ends it for good; Settings › General can open it again.
enum OnboardingPolicy {
    static let hasLaunchedBeforeKey = "hasLaunchedBefore"
    /// The welcome was shown and not yet finished or skipped.
    static let inProgressKey = "onboardingInProgress"

    /// Read at launch, before `hasLaunchedBefore` is set for this launch.
    @MainActor
    static func shouldShow(defaults: UserDefaults, settings: AppSettings) -> Bool {
        guard !settings.onboardingCompleted else { return false }
        return !defaults.bool(forKey: hasLaunchedBeforeKey) || defaults.bool(forKey: inProgressKey)
    }

    @MainActor
    static func markShown(defaults: UserDefaults) {
        defaults.set(true, forKey: inProgressKey)
        defaults.set(true, forKey: hasLaunchedBeforeKey)
    }

    /// Settings › General › Reset Welcome (Beta and Debug builds, for
    /// testing): the welcome shows again at the next launch, as on a new
    /// install. Settings themselves are not reset.
    @MainActor
    static func reset(defaults: UserDefaults, settings: AppSettings) {
        settings.onboardingCompleted = false
        defaults.set(true, forKey: inProgressKey)
    }

    /// Whether the Reset Welcome option is offered: never in Stable
    /// release builds.
    static var offersReset: Bool {
        #if DEBUG
        true
        #else
        !AppIdentity.isStable
        #endif
    }

    @MainActor
    static func markFinished(defaults: UserDefaults, settings: AppSettings) {
        settings.onboardingCompleted = true
        defaults.removeObject(forKey: inProgressKey)
    }
}
