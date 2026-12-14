import Foundation

// Each provider calls only its documented, official endpoints with the
// user's own key. Nothing is scraped and no web session is used.

// MARK: - OpenAI (Costs and Usage APIs, organization Admin key)

/// OpenAI's organization Costs API (`/v1/organization/costs`) and Usage API
/// (`/v1/organization/usage/completions`). Both need an Admin key. OpenAI
/// has no public endpoint for spend limits or remaining credit, so those
/// show as not available.
struct OpenAIUsageProvider: AIUsageProvider {
    let id = "openai"
    let name = "OpenAI API"
    let symbolName = "sparkle"
    let keyHint = "Admin key (sk-admin-…) from platform.openai.com › Organization › Admin keys"
    let coverage = "Spend and tokens this month. Spending limits and remaining credit are not available through OpenAI's API."

    private struct CostPage: Decodable {
        struct Bucket: Decodable {
            struct Result: Decodable {
                struct Amount: Decodable { let value: Double?; let currency: String? }
                let amount: Amount?
            }
            let results: [Result]
        }
        let data: [Bucket]
        let has_more: Bool?
        let next_page: String?
    }

    private struct UsagePage: Decodable {
        struct Bucket: Decodable {
            struct Result: Decodable { let input_tokens: Int?; let output_tokens: Int? }
            let results: [Result]
        }
        let data: [Bucket]
        let has_more: Bool?
        let next_page: String?
    }

    func fetch(key: String) async throws -> AIUsageSnapshot {
        let start = Int(UsagePeriod.monthStartUTC.timeIntervalSince1970)
        let headers = ["Authorization": "Bearer \(key)"]

        var spend = 0.0
        var page: String?
        repeat {
            var components = URLComponents(string: "https://api.openai.com/v1/organization/costs")!
            components.queryItems = [
                URLQueryItem(name: "start_time", value: String(start)),
                URLQueryItem(name: "bucket_width", value: "1d"),
                URLQueryItem(name: "limit", value: "31"),
            ] + (page.map { [URLQueryItem(name: "page", value: $0)] } ?? [])
            let result = try await APIClient.getJSON(CostPage.self, from: components.url!, headers: headers)
            spend += result.data.flatMap(\.results).compactMap { $0.amount?.value }.reduce(0, +)
            page = result.has_more == true ? result.next_page : nil
        } while page != nil

        var tokens = 0
        page = nil
        repeat {
            var components = URLComponents(string: "https://api.openai.com/v1/organization/usage/completions")!
            components.queryItems = [
                URLQueryItem(name: "start_time", value: String(start)),
                URLQueryItem(name: "bucket_width", value: "1d"),
                URLQueryItem(name: "limit", value: "31"),
            ] + (page.map { [URLQueryItem(name: "page", value: $0)] } ?? [])
            let result = try await APIClient.getJSON(UsagePage.self, from: components.url!, headers: headers)
            tokens += result.data.flatMap(\.results).map { ($0.input_tokens ?? 0) + ($0.output_tokens ?? 0) }.reduce(0, +)
            page = result.has_more == true ? result.next_page : nil
        } while page != nil

        return AIUsageSnapshot(periodLabel: "This month (UTC)", spendUSD: spend, tokens: tokens)
    }
}

// MARK: - Anthropic (Usage and Cost Analytics API, Admin key)

/// Anthropic's Usage and Cost Analytics API (`/v1/organizations/analytics/cost`,
/// beta). Needs an Admin API key. Data typically lands within a few hours;
/// the response says where complete data ends, and FOXNOTCH shows that time.
/// Spend limits are not part of this API.
struct AnthropicUsageProvider: AIUsageProvider {
    let id = "anthropic"
    let name = "Anthropic API"
    let symbolName = "asterisk"
    let keyHint = "Admin API key (sk-ant-admin…) from the Claude Console › Settings › Admin keys"
    let coverage = "Spend this month, complete up to the time the API reports (it can lag a few hours). Spend limits are not available through this API."

    private struct CostPage: Decodable {
        struct Row: Decodable { let amount: String? }
        let data: [Row]
        let has_more: Bool?
        let next_page: String?
        let data_refreshed_at: String?
    }

    func fetch(key: String) async throws -> AIUsageSnapshot {
        let headers = [
            "x-api-key": key,
            "anthropic-version": "2023-06-01",
            "anthropic-beta": "analytics-usage-cost-2026-08-24",
        ]
        var cents = 0.0
        var refreshed: Date?
        var page: String?
        repeat {
            var components = URLComponents(string: "https://api.anthropic.com/v1/organizations/analytics/cost")!
            components.queryItems = [
                URLQueryItem(name: "starting_at", value: UsagePeriod.iso(UsagePeriod.monthStartUTC)),
                URLQueryItem(name: "limit", value: "1000"),
            ] + (page.map { [URLQueryItem(name: "page", value: $0)] } ?? [])
            let result = try await APIClient.getJSON(CostPage.self, from: components.url!, headers: headers)
            // `amount` is a decimal string in cents.
            cents += result.data.compactMap { $0.amount.flatMap(Double.init) }.reduce(0, +)
            refreshed = UsagePeriod.parseISO(result.data_refreshed_at) ?? refreshed
            page = result.has_more == true ? result.next_page : nil
        } while page != nil

        var snapshot = AIUsageSnapshot(periodLabel: "This month (UTC)", spendUSD: cents / 100)
        snapshot.dataAsOf = refreshed
        if refreshed == nil { snapshot.notes.append("No data reported yet for this month") }
        return snapshot
    }
}

// MARK: - OpenRouter (key info endpoint)

/// OpenRouter's `GET /api/v1/key`, which reports the key's usage, its
/// credit limit, the remaining amount and how the limit resets.
struct OpenRouterUsageProvider: AIUsageProvider {
    let id = "openrouter"
    let name = "OpenRouter"
    let symbolName = "arrow.triangle.branch"
    let keyHint = "API key (sk-or-…) from openrouter.ai › Keys"
    let coverage = "Usage, the key's credit limit, remaining credit and limit reset, as OpenRouter reports them."

    private struct Response: Decodable {
        struct KeyInfo: Decodable {
            let label: String?
            let usage: Double?
            let usage_monthly: Double?
            let limit: Double?
            let limit_remaining: Double?
            let limit_reset: String?
            let is_free_tier: Bool?
        }
        let data: KeyInfo
    }

    func fetch(key: String) async throws -> AIUsageSnapshot {
        let url = URL(string: "https://openrouter.ai/api/v1/key")!
        let info = try await APIClient.getJSON(Response.self, from: url, headers: ["Authorization": "Bearer \(key)"]).data

        var snapshot: AIUsageSnapshot
        if let monthly = info.usage_monthly {
            snapshot = AIUsageSnapshot(periodLabel: "This month (UTC)", spendUSD: monthly)
        } else {
            snapshot = AIUsageSnapshot(periodLabel: "Key lifetime", spendUSD: info.usage)
        }
        snapshot.limitUSD = info.limit
        snapshot.remainingUSD = info.limit_remaining
        if let reset = info.limit_reset, !reset.isEmpty {
            snapshot.resetDescription = "Limit resets \(reset)"
        }
        if info.limit == nil { snapshot.notes.append("No credit limit set on this key") }
        if info.is_free_tier == true { snapshot.notes.append("Free tier") }
        return snapshot
    }
}
