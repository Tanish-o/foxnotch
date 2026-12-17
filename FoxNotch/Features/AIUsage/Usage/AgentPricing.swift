import Foundation

/// What the tokens would have cost at the provider's published API list
/// prices. This is an estimate for comparison only: a subscription (Pro,
/// Max, Plus, ...) is not billed per token, and FOXNOTCH never sees an
/// actual bill. Shown as "≈ $… API-equivalent".
///
/// Prices are FOXNOTCH's own table, typed in from the provider's official
/// pricing page (no third-party price list). A model that isn't in the
/// table gets no price: its tokens are counted as unpriced and the estimate
/// says so, instead of guessing.
///
/// - Claude: https://platform.claude.com/docs/en/about-claude/pricing
///   (read 2026-12-17). Cache writes 1.25x (5 min) / 2x (1 h) input; cache
///   reads per model; fast mode; US-only inference 1.1x on 4.6 and later;
///   web search $10 per 1,000.
/// - OpenAI (Codex) and Google (Gemini): not included. Their pricing pages
///   couldn't be read when this was written, so no price is shown rather
///   than an unverified one. Add them here from the official pages.
enum AgentPricing {
    static let claudeSource = "platform.claude.com/docs/en/about-claude/pricing"
    static let claudeUpdated = "2026-12-17"

    /// USD per million tokens.
    struct Rate: Equatable, Sendable {
        var input: Double
        var output: Double
        var cacheRead: Double
        /// Fast mode input / output, where the model offers it. Cache rates
        /// scale with it.
        var fast: (input: Double, output: Double)?
        /// Claude 4.6 and later: US-only inference costs 1.1x.
        var geoMultiplier = true
        /// Claude Haiku 5.5: a prompt over this many tokens uses `longRate`.
        var longPromptAbove: Int?
        var longRate: (input: Double, output: Double, cacheRead: Double)?

        var cacheWrite: Double { input * 1.25 }
        var cacheWriteLong: Double { input * 2 }

        static func == (lhs: Rate, rhs: Rate) -> Bool {
            lhs.input == rhs.input && lhs.output == rhs.output && lhs.cacheRead == rhs.cacheRead
                && lhs.fast?.input == rhs.fast?.input && lhs.fast?.output == rhs.fast?.output
                && lhs.geoMultiplier == rhs.geoMultiplier && lhs.longPromptAbove == rhs.longPromptAbove
        }
    }

    /// Model ids as Claude Code writes them (`message.model`).
    static let claude: [String: Rate] = [
        "claude-fable-5-2": Rate(input: 8, output: 40, cacheRead: 0.20, fast: (16, 80)),
        "claude-mythos-5-2": Rate(input: 8, output: 40, cacheRead: 0.20, fast: (16, 80)),
        "claude-fable-5-1": Rate(input: 10, output: 50, cacheRead: 0.25),
        "claude-mythos-5-1": Rate(input: 10, output: 50, cacheRead: 0.25),
        "claude-fable-5": Rate(input: 10, output: 50, cacheRead: 1),
        "claude-mythos-5": Rate(input: 10, output: 50, cacheRead: 1),
        "claude-opus-5-5": Rate(input: 4, output: 20, cacheRead: 0.20, fast: (8, 40)),
        "claude-opus-5": Rate(input: 5, output: 25, cacheRead: 0.50, fast: (10, 50)),
        "claude-opus-4-8": Rate(input: 5, output: 25, cacheRead: 0.50),
        "claude-opus-4-7": Rate(input: 5, output: 25, cacheRead: 0.50),
        "claude-opus-4-6": Rate(input: 5, output: 25, cacheRead: 0.50),
        "claude-opus-4-5": Rate(input: 5, output: 25, cacheRead: 0.50, geoMultiplier: false),
        "claude-opus-4-1": Rate(input: 15, output: 75, cacheRead: 1.50, geoMultiplier: false),
        "claude-opus-4": Rate(input: 15, output: 75, cacheRead: 1.50, geoMultiplier: false),
        "claude-sonnet-5-5": Rate(input: 2, output: 10, cacheRead: 0.10),
        "claude-sonnet-5": Rate(input: 2, output: 10, cacheRead: 0.20),
        "claude-sonnet-4-6": Rate(input: 3, output: 15, cacheRead: 0.30),
        "claude-sonnet-4-5": Rate(input: 3, output: 15, cacheRead: 0.30, geoMultiplier: false),
        "claude-sonnet-4": Rate(input: 3, output: 15, cacheRead: 0.30, geoMultiplier: false),
        "claude-haiku-5-5": Rate(input: 0.10, output: 0.50, cacheRead: 0.01,
                                 longPromptAbove: 100_000, longRate: (0.50, 2.50, 0.05)),
        "claude-haiku-4-5": Rate(input: 1, output: 5, cacheRead: 0.10, geoMultiplier: false),
    ]

    static let webSearchUSD = 0.01

    /// The table's rate for a model id. Accepts the ids exactly as listed,
    /// with a dated snapshot suffix (`claude-sonnet-4-5-20250929`), a
    /// platform prefix (`us.anthropic.…`, `anthropic.…`), a Vertex
    /// `@date` or a context suffix (`[1m]`). A newer model that merely
    /// starts like a listed one (`claude-opus-4-9`) gets no price.
    static func claudeRate(_ model: String) -> Rate? {
        var id = model.lowercased()
        if let bracket = id.firstIndex(of: "[") { id = String(id[..<bracket]) }
        if let at = id.firstIndex(of: "@") { id = String(id[..<at]) }
        if let range = id.range(of: "anthropic.") { id = String(id[range.upperBound...]) }
        if let colon = id.firstIndex(of: ":") { id = String(id[..<colon]) }
        // Bedrock's "-v1" version suffix.
        if let dash = id.lastIndex(of: "-"), id[id.index(after: dash)...].first == "v",
           id[id.index(dash, offsetBy: 2)...].allSatisfy(\.isNumber), id.index(dash, offsetBy: 2) < id.endIndex {
            id = String(id[..<dash])
        }
        if let rate = claude[id] { return rate }
        // A dated snapshot: "<listed id>-YYYYMMDD" (optionally "-v1").
        for (key, rate) in claude where id.hasPrefix(key + "-") {
            let rest = id.dropFirst(key.count + 1).split(separator: "-").first ?? ""
            if rest.count == 8, rest.allSatisfy(\.isNumber) { return rate }
        }
        return nil
    }

    /// Estimated API cost of one response in USD, or nil when the model
    /// has no verified price.
    static func cost(_ record: AgentUsageRecord) -> Double? {
        if let reported = record.reportedCostUSD, reported >= 0 { return reported }
        switch record.source {
        case .claude: return claudeCost(record)
        case .codex, .gemini, .opencode: return nil
        }
    }

    static func claudeCost(_ record: AgentUsageRecord) -> Double? {
        guard let rate = claudeRate(record.model) else { return nil }
        let tokens = record.tokens
        var input = rate.input
        var output = rate.output
        var cacheRead = rate.cacheRead
        let prompt = tokens.input + tokens.cacheRead + tokens.allCacheWrites
        if let limit = rate.longPromptAbove, prompt > limit, let long = rate.longRate {
            input = long.input
            output = long.output
            cacheRead = long.cacheRead
        }
        if record.fast, let fast = rate.fast {
            // Cache multipliers apply on top of the fast rates.
            cacheRead *= fast.input / input
            input = fast.input
            output = fast.output
        }
        var usd = (Double(tokens.input) * input
            + Double(tokens.output) * output
            + Double(tokens.cacheRead) * cacheRead
            + Double(tokens.cacheWrite) * input * 1.25
            + Double(tokens.cacheWriteLong) * input * 2) / 1_000_000
        if record.usOnly, rate.geoMultiplier { usd *= 1.1 }
        usd += Double(record.webSearches) * webSearchUSD
        return usd
    }
}
