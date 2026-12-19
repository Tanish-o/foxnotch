import Foundation

/// An app chosen in a Focus profile's lists, by bundle identifier.
struct FocusApp: Codable, Hashable, Identifiable {
    var bundleID: String
    var name: String
    var id: String { bundleID }
}

/// What distraction control does when a listed app comes forward.
enum FocusStrictness: String, Codable, CaseIterable, Identifiable {
    /// A gentle reminder in the island; the app stays.
    case flexible
    /// The app is hidden again at once (FOXNOTCH says so in the island).
    case strict

    var id: String { rawValue }
    var title: String { self == .strict ? "Strict" : "Flexible" }
    var explanation: String {
        switch self {
        case .flexible: "Opening a distracting app shows a short reminder in the island. Nothing is hidden."
        case .strict: "Opening a distracting app hides it again straight away, until the focus session ends."
        }
    }
}

/// How the full-screen break looks (Settings › Focus).
enum FocusBreakStyle: String, Codable, CaseIterable, Identifiable {
    case system, dark, light, glass

    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "System"
        case .dark: "Dark"
        case .light: "Light"
        case .glass: "Liquid Glass"
        }
    }
}

/// A saved way of focusing (Deep Work, Coding, Study, …): its own
/// lengths, break preferences and distraction rules (DECISIONS A49).
struct FocusProfile: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var symbol: String
    var focusMinutes: Int
    var shortBreakMinutes: Int
    var longBreakMinutes: Int
    var rounds: Int
    /// Start the next break or focus session by itself.
    var autoContinue: Bool
    /// Cover the screens during breaks (A48).
    var breakScreen: Bool
    var strictness: FocusStrictness
    /// Apps that count as distractions during focus sessions.
    var blockedApps: [FocusApp]
    /// If not empty: every other app counts as a distraction.
    var allowedApps: [FocusApp]
    /// Hide distracting apps that are already open when focus begins.
    var hideOnStart: Bool
    /// Show the apps FOXNOTCH hid again when the focus session ends.
    var restoreApps: Bool
    /// Shortcuts (Shortcuts app) run when a focus session starts and ends,
    /// typically "Set Focus" on and off: macOS then silences notifications,
    /// calls and messages by that Focus's own rules. Empty: none.
    var startShortcut: String
    var endShortcut: String

    init(id: UUID = UUID(), name: String, symbol: String, focus: Int, shortBreak: Int, longBreak: Int, rounds: Int,
         autoContinue: Bool = false, breakScreen: Bool = true, strictness: FocusStrictness = .flexible) {
        self.id = id
        self.name = name
        self.symbol = symbol
        focusMinutes = focus
        shortBreakMinutes = shortBreak
        longBreakMinutes = longBreak
        self.rounds = rounds
        self.autoContinue = autoContinue
        self.breakScreen = breakScreen
        self.strictness = strictness
        blockedApps = []
        allowedApps = []
        hideOnStart = false
        restoreApps = true
        startShortcut = ""
        endShortcut = ""
    }

    /// The built-in profiles. Custom starts from the lengths the user had
    /// before profiles existed, so upgrading changes nothing.
    static func builtIns(custom: (focus: Int, shortBreak: Int, longBreak: Int, rounds: Int, autoContinue: Bool, breakScreen: Bool))
        -> [FocusProfile] {
        [
            FocusProfile(name: "Deep Work", symbol: "brain.head.profile", focus: 50, shortBreak: 10, longBreak: 30, rounds: 3,
                         strictness: .strict),
            FocusProfile(name: "Coding", symbol: "chevron.left.forwardslash.chevron.right", focus: 45, shortBreak: 10,
                         longBreak: 20, rounds: 4),
            FocusProfile(name: "Study", symbol: "book.closed.fill", focus: 25, shortBreak: 5, longBreak: 15, rounds: 4),
            FocusProfile(name: "Reading", symbol: "text.book.closed.fill", focus: 30, shortBreak: 5, longBreak: 15, rounds: 4),
            FocusProfile(name: "Gaming", symbol: "gamecontroller.fill", focus: 60, shortBreak: 10, longBreak: 20, rounds: 3,
                         breakScreen: false),
            FocusProfile(name: "Custom", symbol: "slider.horizontal.3", focus: custom.focus, shortBreak: custom.shortBreak,
                         longBreak: custom.longBreak, rounds: custom.rounds, autoContinue: custom.autoContinue,
                         breakScreen: custom.breakScreen),
        ]
    }

    /// The identifier of a running app this profile counts as a
    /// distraction. FOXNOTCH and Finder never are.
    func isDistraction(_ bundleID: String?) -> Bool {
        guard let bundleID, !Self.neverDistracting.contains(bundleID),
              bundleID != Bundle.main.bundleIdentifier else { return false }
        if blockedApps.contains(where: { $0.bundleID == bundleID }) { return true }
        return !allowedApps.isEmpty && !allowedApps.contains(where: { $0.bundleID == bundleID })
    }

    /// Whether this profile asks distraction control to do anything.
    var hasDistractionRules: Bool {
        !blockedApps.isEmpty || !allowedApps.isEmpty || !startShortcut.isEmpty || !endShortcut.isEmpty
    }

    static let neverDistracting: Set<String> = [
        "com.apple.finder", "com.apple.loginwindow", "com.apple.systempreferences", "com.apple.SecurityAgent",
        "com.apple.dock", "com.apple.controlcenter", "com.apple.notificationcenterui", "com.apple.Spotlight",
    ]
}
