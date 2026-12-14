import Foundation
import Network
import Observation

/// Whether the Mac is online, so network modules can pause instead of
/// failing repeatedly, and resume as soon as the connection returns.
@MainActor
@Observable
final class Connectivity {
    static let shared = Connectivity()

    private(set) var isOnline = true

    @ObservationIgnored private var monitor: NWPathMonitor?

    private init() {}

    /// Starts watching (once). Cheap: the system pushes path changes.
    func start() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                guard let self, self.isOnline != online else { return }
                self.isOnline = online
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.foxnotch.connectivity"))
        self.monitor = monitor
    }
}

/// A failed request, with a message that is safe to show (never the key).
enum APIError: LocalizedError, Equatable {
    case offline
    case unauthorized
    case rateLimited
    case http(Int)
    case invalidResponse
    case message(String)

    var errorDescription: String? {
        switch self {
        case .offline: "Offline"
        case .unauthorized: "Key rejected (check the key and its permissions)"
        case .rateLimited: "Rate limit or daily quota reached"
        case .http(let code): "Server error (HTTP \(code))"
        case .invalidResponse: "Unexpected response"
        case .message(let text): text
        }
    }
}

/// Minimal JSON-over-HTTPS client for the activity modules. No cookies, no
/// cache on disk, short timeouts. Keys travel only in headers or, where the
/// provider requires it, in the HTTPS query string, and are never logged.
enum APIClient {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.waitsForConnectivity = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    static func get(_ url: URL, headers: [String: String] = [:]) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(error.code) {
            throw APIError.offline
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        switch http.statusCode {
        case 200..<300: return (data, http)
        case 401, 403: throw APIError.unauthorized
        case 429: throw APIError.rateLimited
        default: throw APIError.http(http.statusCode)
        }
    }

    static func getJSON<T: Decodable>(_ type: T.Type, from url: URL, headers: [String: String] = [:]) async throws -> T {
        let (data, _) = try await get(url, headers: headers)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.invalidResponse
        }
    }
}
