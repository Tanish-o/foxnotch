import Foundation

/// What a provider's official API reported. Every field is optional: a
/// provider fills in only what its API actually returns, and the views show
/// "Not available" for the rest. Nothing here is estimated.
struct AIUsageSnapshot: Equatable {
    /// e.g. "This month (UTC)" or "Key lifetime".
    var periodLabel: String
    /// Spend in US dollars for the period.
    var spendUSD: Double?
    /// Tokens used in the period (input + output), if the API reports them.
    var tokens: Int?
    /// Spending limit in US dollars, as the API states it.
    var limitUSD: Double?
    /// Remaining amount under the limit, as the API states it.
    var remainingUSD: Double?
    /// When the limit resets, in the API's own words (e.g. "monthly").
    var resetDescription: String?
    /// Where complete data ends, when the API says (reports can lag).
    var dataAsOf: Date?
    /// Short facts worth showing (e.g. "Free tier").
    var notes: [String] = []
    var fetchedAt = Date()

    enum Level: Equatable { case normal, warning, limitReached }

    /// Warning at 90 % of a stated limit, reached at 0 remaining. Without a
    /// stated limit there is no warning: FOXNOTCH never guesses a limit.
    var level: Level {
        guard let limitUSD, limitUSD > 0 else { return .normal }
        let remaining = remainingUSD ?? spendUSD.map { limitUSD - $0 }
        guard let remaining else { return .normal }
        if remaining <= 0 { return .limitReached }
        if remaining / limitUSD <= 0.1 { return .warning }
        return .normal
    }

    var usedFraction: Double? {
        guard let limitUSD, limitUSD > 0 else { return nil }
        if let remainingUSD { return min(max(1 - remainingUSD / limitUSD, 0), 1) }
        if let spendUSD { return min(max(spendUSD / limitUSD, 0), 1) }
        return nil
    }
}

/// One AI provider with an official usage or billing API.
///
/// To add a provider: conform to this protocol, call only endpoints the
/// provider documents, and add it to `AIUsageProviders.all`.
protocol AIUsageProvider: Sendable {
    /// Stable id; also the Keychain account for its key.
    var id: String { get }
    var name: String { get }
    var symbolName: String { get }
    /// Which key to paste, shown in Settings.
    var keyHint: String { get }
    /// What this API can and cannot tell, shown in Settings.
    var coverage: String { get }

    func fetch(key: String) async throws -> AIUsageSnapshot
}

/// AI services whose usage limits are not available through any public API.
/// Listed so the island can say so instead of showing nothing (or guessing).
struct AIUnavailableService: Identifiable {
    let id: String
    let name: String
    let reason: String
}

enum AIUsageProviders {
    static let all: [any AIUsageProvider] = [
        OpenAIUsageProvider(),
        AnthropicUsageProvider(),
        OpenRouterUsageProvider(),
    ]

    static var keyAccounts: [String] { all.map { "ai.\($0.id)" } }

    static func account(for provider: any AIUsageProvider) -> String { "ai.\(provider.id)" }

    static let unavailable: [AIUnavailableService] = [
        AIUnavailableService(id: "chatgpt", name: "ChatGPT (Free, Plus, Pro)",
                             reason: "Message limits for the ChatGPT app aren't published through any public API."),
        AIUnavailableService(id: "claude", name: "Claude.ai (Free, Pro, Max)",
                             reason: "Claude app usage limits aren't available through any public API."),
        AIUnavailableService(id: "gemini", name: "Gemini app and Gemini API",
                             reason: "Neither the Gemini app nor Gemini API keys have a public usage endpoint; see Google AI Studio."),
    ]
}

// MARK: - Date helpers

enum UsagePeriod {
    /// Midnight UTC on the first day of the current month.
    static var monthStartUTC: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = calendar.dateComponents([.year, .month], from: Date())
        return calendar.date(from: parts) ?? Date()
    }

    static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static func parseISO(_ text: String?) -> Date? {
        guard let text else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}
