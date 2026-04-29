import Foundation

/// Service pour interroger les endpoints GTFS du backend.
/// Fournit la grille horaire previsionnelle (tous les departs de la journee).
actor GTFSService {

    static let shared = GTFSService()

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        return URLSession(configuration: cfg)
    }()

    // MARK: - Types

    struct GTFSDeparture: Sendable {
        let departureTime: String   // "HH:MM:SS"
        let headsign: String
        let tripId: String
        let routeId: String
        let directionId: Int
    }

    struct GTFSResponse: Decodable {
        let stop_id: String
        let date: String
        let departures: [Item]

        struct Item: Decodable {
            let departure_time: String
            let headsign: String?
            let trip_id: String
            let route_id: String
            let direction_id: Int?
        }
    }

    // MARK: - API publique

    /// Recupere tous les departs GTFS pour un arret et une date.
    /// - Parameters:
    ///   - stopId: ID de l'arret au format "stop_area:IDFM:XXXXX" ou le numero seul
    ///   - date: Date souhaitee (defaut: aujourd'hui)
    ///   - lineId: Filtrer par ligne (optionnel, ex: "IDFM:C01742")
    func fetchSchedule(
        stopId: String,
        date: Date = Date(),
        lineId: String? = nil
    ) async throws -> [GTFSDeparture] {
        let dateStr = Self.dateFormatter.string(from: date)

        var components = URLComponents(string: Constants.Backend.baseURL + "/api/v1/gtfs/departures")!
        var queryItems = [
            URLQueryItem(name: "stop_id", value: stopId),
            URLQueryItem(name: "date", value: dateStr),
        ]
        if let lineId {
            queryItems.append(URLQueryItem(name: "line_id", value: lineId))
        }
        components.queryItems = queryItems

        guard let url = components.url else {
            throw GTFSError.invalidURL
        }

        var request = URLRequest(url: url)
        let token = try await AppAttestService.shared.validToken()
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)

        guard let http = response as? HTTPURLResponse else {
            throw GTFSError.networkError
        }
        guard http.statusCode == 200 else {
            throw GTFSError.httpError(http.statusCode)
        }

        let decoded = try JSONDecoder().decode(GTFSResponse.self, from: data)

        return decoded.departures.map { item in
            GTFSDeparture(
                departureTime: item.departure_time,
                headsign: item.headsign ?? "Terminus inconnu",
                tripId: item.trip_id,
                routeId: item.route_id,
                directionId: item.direction_id ?? 0
            )
        }
    }

    // MARK: - Helpers

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()
}

// MARK: - Erreurs

enum GTFSError: LocalizedError {
    case invalidURL
    case networkError
    case httpError(Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "URL GTFS invalide."
        case .networkError:
            return "Erreur reseau GTFS."
        case .httpError(let code):
            return "Erreur HTTP GTFS \(code)."
        }
    }
}
