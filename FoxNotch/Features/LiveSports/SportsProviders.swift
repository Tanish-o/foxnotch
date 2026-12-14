import Foundation

// MARK: - Football: API-Football (api-sports.io)

/// API-Football v3 (https://www.api-football.com), an authorised football
/// data API. The user supplies their own key (`x-apisports-key`).
struct APIFootballProvider: SportsProvider {
    let sport = Sport.football
    let name = "API-Football (api-sports.io)"
    let keyHint = "API key from dashboard.api-football.com"
    let quotaNote = "The free plan allows 100 requests a day; one refresh of all followed matches is one request."

    private static let base = "https://v3.football.api-sports.io"

    private struct Response: Decodable {
        let response: [Fixture]
    }

    private struct Fixture: Decodable {
        struct Info: Decodable {
            struct Status: Decodable { let short: String?; let long: String?; let elapsed: Int?; let extra: Int? }
            let id: Int
            let date: String?
            let status: Status
        }
        struct League: Decodable { let name: String? }
        struct Teams: Decodable {
            struct Team: Decodable { let name: String? }
            let home: Team
            let away: Team
        }
        struct Goals: Decodable { let home: Int?; let away: Int? }
        struct Event: Decodable {
            struct Time: Decodable { let elapsed: Int?; let extra: Int? }
            struct Named: Decodable { let name: String? }
            let time: Time?
            let team: Named?
            let player: Named?
            let type: String?
            let detail: String?
        }
        let fixture: Info
        let league: League?
        let teams: Teams
        let goals: Goals?
        let events: [Event]?
    }

    func currentMatches(key: String) async throws -> [SportsMatch] {
        try await fetch(query: [URLQueryItem(name: "live", value: "all")], key: key)
    }

    func refresh(ids: [String], key: String) async throws -> [SportsMatch] {
        guard !ids.isEmpty else { return [] }
        // Up to 20 fixtures per request.
        var result: [SportsMatch] = []
        for chunk in stride(from: 0, to: ids.count, by: 20).map({ Array(ids[$0..<min($0 + 20, ids.count)]) }) {
            result += try await fetch(query: [URLQueryItem(name: "ids", value: chunk.joined(separator: "-"))], key: key)
        }
        return result
    }

    private func fetch(query: [URLQueryItem], key: String) async throws -> [SportsMatch] {
        var components = URLComponents(string: Self.base + "/fixtures")!
        components.queryItems = query
        let (data, _) = try await APIClient.get(components.url!, headers: ["x-apisports-key": key])
        // API-Football reports key and quota problems with HTTP 200 and an
        // `errors` object, so check it before decoding fixtures.
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let errors = object["errors"] as? [String: Any], let first = errors.values.first {
            throw APIError.message("API-Football: \(first)")
        }
        guard let decoded = try? JSONDecoder().decode(Response.self, from: data) else { throw APIError.invalidResponse }
        return decoded.response.map(Self.match)
    }

    private static func match(_ fixture: Fixture) -> SportsMatch {
        let short = fixture.fixture.status.short ?? ""
        let phase: MatchPhase = switch short {
        case "TBD", "NS": .scheduled
        case "1H", "2H", "ET", "P", "LIVE": .live
        case "HT", "BT": .interval
        case "FT", "AET", "PEN": .finished
        default: .interrupted
        }
        var clock: String?
        if phase == .live, let elapsed = fixture.fixture.status.elapsed {
            clock = fixture.fixture.status.extra.map { "\(elapsed)+\($0)'" } ?? "\(elapsed)'"
        }
        let status: String = switch phase {
        case .live: short == "P" ? "Penalties" : (clock ?? "Live")
        case .interval: short == "HT" ? "Half time" : "Break"
        case .finished: short == "FT" ? "Full time" : (short == "AET" ? "After extra time" : "Penalties")
        case .scheduled: "Not started"
        case .interrupted: fixture.fixture.status.long ?? short
        }
        let homeName = fixture.teams.home.name ?? "Home"
        let awayName = fixture.teams.away.name ?? "Away"
        let events: [MatchEvent] = (fixture.events ?? []).enumerated().compactMap { index, event in
            let kind: MatchEvent.Kind
            switch (event.type?.lowercased(), event.detail?.lowercased()) {
            case ("goal", "own goal"): kind = .ownGoal
            case ("goal", "penalty"): kind = .penalty
            case ("goal", "missed penalty"): return nil
            case ("goal", _): kind = .goal
            case ("card", let detail?) where detail.contains("red"): kind = .redCard
            case ("card", _): kind = .yellowCard
            default: return nil
            }
            var time: String?
            if let elapsed = event.time?.elapsed {
                time = event.time?.extra.map { "\(elapsed)+\($0)'" } ?? "\(elapsed)'"
            }
            return MatchEvent(id: "\(index)", kind: kind, time: time, team: event.team?.name, player: event.player?.name)
        }
        return SportsMatch(
            id: "football:\(fixture.fixture.id)",
            sport: .football,
            providerID: String(fixture.fixture.id),
            competition: fixture.league?.name,
            home: TeamLine(name: homeName, short: TeamCode.make(homeName), score: fixture.goals?.home.map(String.init)),
            away: TeamLine(name: awayName, short: TeamCode.make(awayName), score: fixture.goals?.away.map(String.init)),
            phase: phase,
            status: status,
            clock: clock,
            homeGoals: fixture.goals?.home,
            awayGoals: fixture.goals?.away,
            events: events,
            startDate: UsagePeriod.parseISO(fixture.fixture.date)
        )
    }
}

// MARK: - Cricket: CricketData.org (cricapi)

/// CricketData.org (https://cricketdata.org), an authorised cricket data API.
/// The user supplies their own key, which this API takes as a query
/// parameter (sent over HTTPS only, never logged).
struct CricketDataProvider: SportsProvider {
    let sport = Sport.cricket
    let name = "CricketData.org"
    let keyHint = "API key from cricketdata.org › Member area"
    let quotaNote = "The free plan allows 100 requests a day; each followed match costs one request per refresh."

    private static let base = "https://api.cricapi.com/v1"

    private struct ListResponse: Decodable {
        let status: String?
        let reason: String?
        let data: [Match]?
    }

    private struct InfoResponse: Decodable {
        let status: String?
        let reason: String?
        let data: Match?
    }

    private struct Match: Decodable {
        struct TeamInfo: Decodable { let name: String?; let shortname: String? }
        struct Score: Decodable { let r: Int?; let w: Int?; let o: Double?; let inning: String? }
        let id: String
        let name: String?
        let matchType: String?
        let status: String?
        let dateTimeGMT: String?
        let teams: [String]?
        let teamInfo: [TeamInfo]?
        let score: [Score]?
        let matchStarted: Bool?
        let matchEnded: Bool?
    }

    func currentMatches(key: String) async throws -> [SportsMatch] {
        var components = URLComponents(string: Self.base + "/currentMatches")!
        components.queryItems = [URLQueryItem(name: "apikey", value: key), URLQueryItem(name: "offset", value: "0")]
        let response = try await APIClient.getJSON(ListResponse.self, from: components.url!)
        guard response.status == "success" else { throw APIError.message("CricketData: \(response.reason ?? "request failed")") }
        return (response.data ?? []).map(Self.match).filter { $0.phase != .finished }
    }

    func refresh(ids: [String], key: String) async throws -> [SportsMatch] {
        var result: [SportsMatch] = []
        for id in ids {
            var components = URLComponents(string: Self.base + "/match_info")!
            components.queryItems = [URLQueryItem(name: "apikey", value: key), URLQueryItem(name: "id", value: id)]
            let response = try await APIClient.getJSON(InfoResponse.self, from: components.url!)
            guard response.status == "success", let match = response.data else {
                throw APIError.message("CricketData: \(response.reason ?? "request failed")")
            }
            result.append(Self.match(match))
        }
        return result
    }

    private static func match(_ match: Match) -> SportsMatch {
        let names = match.teams ?? []
        let homeName = names.first ?? "Team 1"
        let awayName = names.count > 1 ? names[1] : "Team 2"
        func short(_ name: String) -> String {
            match.teamInfo?.first { $0.name == name }?.shortname ?? TeamCode.make(name)
        }
        let innings: [InningsLine] = (match.score ?? []).map {
            InningsLine(label: $0.inning ?? "", runs: $0.r ?? 0, wickets: $0.w ?? 0, overs: $0.o ?? 0)
        }
        /// Latest innings of a team, as "245/6".
        func score(for name: String) -> String? {
            guard let line = innings.last(where: { $0.label.localizedCaseInsensitiveContains(name) }) else { return nil }
            return line.wickets >= 10 ? "\(line.runs)" : "\(line.runs)/\(line.wickets)"
        }
        let status = match.status ?? ""
        let phase: MatchPhase
        if match.matchEnded == true {
            phase = .finished
        } else if match.matchStarted == true {
            let lower = status.lowercased()
            phase = lower.contains("innings break") || lower.contains("stumps") || lower.contains("lunch")
                || lower.contains("tea") || lower.contains("drinks") ? .interval : .live
        } else {
            phase = .scheduled
        }
        return SportsMatch(
            id: "cricket:\(match.id)",
            sport: .cricket,
            providerID: match.id,
            competition: match.matchType?.uppercased(),
            home: TeamLine(name: homeName, short: short(homeName), score: score(for: homeName)),
            away: TeamLine(name: awayName, short: short(awayName), score: score(for: awayName)),
            phase: phase,
            status: status.isEmpty ? (phase == .scheduled ? "Not started" : "Live") : status,
            innings: innings,
            startDate: UsagePeriod.parseISO(match.dateTimeGMT.map { $0.hasSuffix("Z") ? $0 : $0 + "Z" })
        )
    }
}
