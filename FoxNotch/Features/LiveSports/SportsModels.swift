import Foundation

/// A sport FOXNOTCH can follow. To add one: add a case, write a
/// `SportsProvider` for an authorised API, and register it in
/// `SportsProviders.make`.
enum Sport: String, Codable, CaseIterable, Identifiable, Sendable {
    case football, cricket

    var id: String { rawValue }

    var title: String {
        switch self {
        case .football: "Football"
        case .cricket: "Cricket"
        }
    }

    var symbolName: String {
        switch self {
        case .football: "soccerball"
        case .cricket: "cricket.ball"
        }
    }

    /// Keychain account for this sport's API key.
    var keyAccount: String { "sports.\(rawValue)" }
}

/// Where a match is, in sport-neutral terms.
enum MatchPhase: String, Codable, Sendable {
    case scheduled
    case live
    /// Half time, innings break, drinks… (play stopped but not over).
    case interval
    case finished
    /// Postponed, abandoned, cancelled, suspended.
    case interrupted

    /// Polling continues during play and breaks only.
    var isInPlay: Bool { self == .live || self == .interval }
}

struct TeamLine: Equatable, Codable, Sendable {
    var name: String
    /// Three-ish letter code for the compact island.
    var short: String
    /// Score as displayed: "2" in football, "245/6" in cricket.
    var score: String?
}

/// A notable moment, as reported by the API.
struct MatchEvent: Equatable, Codable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case goal, ownGoal, penalty, yellowCard, redCard, wicket, other }
    var id: String
    var kind: Kind
    /// e.g. "67'" or "45+2'".
    var time: String?
    var team: String?
    var player: String?
}

/// One innings line in cricket.
struct InningsLine: Equatable, Codable, Sendable {
    var label: String
    var runs: Int
    var wickets: Int
    var overs: Double
}

/// One match, normalised from any provider.
struct SportsMatch: Equatable, Codable, Identifiable, Sendable {
    /// "<sport>:<provider id>", unique across providers.
    var id: String
    var sport: Sport
    var providerID: String
    var competition: String?
    var home: TeamLine
    var away: TeamLine
    var phase: MatchPhase
    /// Status in the API's words (short): "45+2'", "HT", "Innings break",
    /// "India need 34 runs in 20 balls".
    var status: String
    /// Football clock ("67'"), when live.
    var clock: String?
    var homeGoals: Int?
    var awayGoals: Int?
    var events: [MatchEvent] = []
    var innings: [InningsLine] = []
    var startDate: Date?

    var redCards: Int { events.filter { $0.kind == .redCard }.count }
    var goalCount: Int { (homeGoals ?? 0) + (awayGoals ?? 0) }
    var totalWickets: Int { innings.last?.wickets ?? 0 }

    var title: String { "\(home.name) v \(away.name)" }
}

/// An authorised sports data API. Each one needs the user's own key.
protocol SportsProvider: Sendable {
    var sport: Sport { get }
    var name: String { get }
    var keyHint: String { get }
    var quotaNote: String { get }

    /// Matches in play now (and, where the API lists them, about to start).
    func currentMatches(key: String) async throws -> [SportsMatch]
    /// Fresh data for the given matches (provider ids).
    func refresh(ids: [String], key: String) async throws -> [SportsMatch]
}

enum SportsProviders {
    static func make(_ sport: Sport) -> any SportsProvider {
        switch sport {
        case .football: APIFootballProvider()
        case .cricket: CricketDataProvider()
        }
    }

    static var keyAccounts: [String] { Sport.allCases.map(\.keyAccount) }
}

enum TeamCode {
    private static let filler: Set<String> = ["fc", "cf", "afc", "sc", "ac", "the", "de", "club", "cd", "ssc", "as"]

    /// A short code when the API gives none: "Arsenal" → "ARS",
    /// "Manchester City" → "MCI", "Real Madrid" → "RMA".
    static func make(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "-" })
            .map(String.init)
            .filter { !filler.contains($0.lowercased()) }
        guard let first = words.first else { return String(name.prefix(3)).uppercased() }
        if words.count >= 2, let second = words.dropFirst().first {
            return (String(first.prefix(1)) + String(second.prefix(2))).uppercased()
        }
        return String(first.prefix(3)).uppercased()
    }
}
