import Foundation

// MARK: - Domain types (public, consommés par les ViewModels)

/// Un prochain départ temps réel pour un arrêt donné, issu de l'API SIRI Lite PRIM.
public struct RealTimeDeparture {
    public let lineRef: String            // ex: "STIF:Line::C01742:"
    public let headsign: String           // destination affichée
    public let aimedDeparture: Date       // heure théorique SIRI
    public let expectedDeparture: Date?   // heure temps réel (nil si non disponible)
    public let status: DepartureStatus

    public enum DepartureStatus: String {
        case onTime    = "onTime"
        case delayed   = "delayed"
        case cancelled = "cancelled"
        case early     = "early"
        case unknown
    }

    /// Retard en minutes entier, nil si non disponible ou nul (pas de décalage).
    public var delayMinutes: Int? {
        guard let expected = expectedDeparture else { return nil }
        let delta = Int(expected.timeIntervalSince(aimedDeparture) / 60)
        return delta == 0 ? nil : delta
    }

    /// Vrai si une heure temps réel est disponible pour ce départ.
    public var isRealTime: Bool { expectedDeparture != nil }
}

// MARK: - Erreurs

public enum PRIMError: LocalizedError {
    case apiKeyMissing
    case networkError(Error)
    case httpError(Int)
    case rateLimited          // 429
    case unauthorized         // 401
    case decodingFailed(Error)

    public var errorDescription: String? {
        switch self {
        case .apiKeyMissing:
            return "Clé API PRIM manquante."
        case .networkError(let underlying):
            return "Erreur réseau : \(underlying.localizedDescription)"
        case .httpError(let code):
            return "Erreur HTTP \(code)."
        case .rateLimited:
            return "Limite de débit atteinte (HTTP 429). Réessayez dans quelques secondes."
        case .unauthorized:
            return "Clé API invalide ou non autorisée (HTTP 401)."
        case .decodingFailed(let underlying):
            return "Impossible de décoder la réponse PRIM : \(underlying.localizedDescription)"
        }
    }
}

// MARK: - Service principal

/// Client SIRI Lite pour l'API PRIM d'IDF Mobilités.
/// Implémenté en `actor` pour la sécurité des accès concurrents.
///
/// TTL recommandé pour les consommateurs :
///   - prochains départs : 30 s (données temps réel très volatiles)
///   - perturbations     : 60 s (cf. Constants.API.refreshInterval)
public actor PRIMService {

    public static let shared = PRIMService()

    // URLSession dédiée : timeout court pour ne pas bloquer l'UI.
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest  = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    /// Décodeur ISO 8601 avec support des secondes fractionnaires.
    /// L'API PRIM renvoie des timestamps du type "2024-01-15T07:44:00+01:00".
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)

            // Stratégie 1 : ISO8601DateFormatter standard (avec offset)
            let isoFull = ISO8601DateFormatter()
            isoFull.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = isoFull.date(from: raw) { return date }

            // Stratégie 2 : sans secondes fractionnaires
            let isoBasic = ISO8601DateFormatter()
            isoBasic.formatOptions = [.withInternetDateTime]
            if let date = isoBasic.date(from: raw) { return date }

            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Date non reconnue : \(raw)"
            )
        }
        return d
    }()

    // MARK: - API publique

    /// Récupère les prochains départs temps réel pour un arrêt PRIM.
    ///
    /// - Parameters:
    ///   - stopId: Identifiant PRIM de l'arrêt (ex: "STIF:StopPoint:Q:15940:")
    ///   - apiKey: Clé API PRIM (doit être stockée en Keychain, jamais en dur).
    /// - Returns: Liste triée par `aimedDeparture` croissant.
    /// - Throws: `PRIMError`
    public func fetchNextDepartures(stopId: String, apiKey: String) async throws -> [RealTimeDeparture] {
        guard !apiKey.isEmpty else { throw PRIMError.apiKeyMissing }

        let url = try buildURL(path: "/stop-monitoring", queryItems: [
            URLQueryItem(name: "MonitoringRef", value: stopId)
        ])

        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "apikey")

        let data = try await performRequest(request)
        let envelope = try decode(SiriEnvelope.self, from: data)

        let visits = envelope.siri.serviceDelivery.stopMonitoringDelivery
            .flatMap { $0.monitoredStopVisit ?? [] }

        let departures: [RealTimeDeparture] = visits.compactMap { visit in
            let journey = visit.monitoredVehicleJourney
            let call    = journey.monitoredCall

            // On ignore les visites sans heure théorique (donnée requise).
            guard let aimed = call.aimedDepartureTime else { return nil }

            let headsign = journey.destinationName?.first?.value
                ?? journey.publishedLineName?.first?.value
                ?? ""

            let rawStatus = call.departureStatus ?? "unknown"
            let status = RealTimeDeparture.DepartureStatus(rawValue: rawStatus) ?? .unknown

            return RealTimeDeparture(
                lineRef:          journey.lineRef.value,
                headsign:         headsign,
                aimedDeparture:   aimed,
                expectedDeparture: call.expectedDepartureTime,
                status:           status
            )
        }

        return departures.sorted { $0.aimedDeparture < $1.aimedDeparture }
    }

    /// Placeholder Phase 3 — récupération des perturbations pour une ligne.
    public func fetchDisruptions(lineId: String, apiKey: String) async throws -> [String] {
        // Sera implémenté en Phase 3 (endpoint /lines/{lineId}/disruptions ou SituationExchange)
        return []
    }

    // MARK: - Helpers privés

    private func buildURL(path: String, queryItems: [URLQueryItem]) throws -> URL {
        var components = URLComponents(string: Constants.API.primBaseURL + path)
        components?.queryItems = queryItems
        guard let url = components?.url else {
            throw PRIMError.httpError(0) // URL mal formée — ne devrait pas arriver
        }
        return url
    }

    private func performRequest(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse

        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw PRIMError.networkError(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw PRIMError.networkError(URLError(.badServerResponse))
        }

        switch http.statusCode {
        case 200...299:
            return data
        case 401:
            throw PRIMError.unauthorized
        case 429:
            throw PRIMError.rateLimited
        default:
            throw PRIMError.httpError(http.statusCode)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw PRIMError.decodingFailed(error)
        }
    }
}

// MARK: - Modèles Codable SIRI Lite (privés)
// Reproduisent fidèlement la structure imbriquée de la réponse PRIM.
// Les champs optionnels reflètent les variations de l'API (arrêts sans temps réel, etc.).

private struct SiriEnvelope: Decodable {
    let siri: ServiceWrapper

    enum CodingKeys: String, CodingKey {
        case siri = "Siri"
    }
}

private struct ServiceWrapper: Decodable {
    let serviceDelivery: ServiceDelivery

    enum CodingKeys: String, CodingKey {
        case serviceDelivery = "ServiceDelivery"
    }
}

private struct ServiceDelivery: Decodable {
    let responseTimestamp: Date?
    let stopMonitoringDelivery: [StopMonitoringDelivery]

    enum CodingKeys: String, CodingKey {
        case responseTimestamp      = "ResponseTimestamp"
        case stopMonitoringDelivery = "StopMonitoringDelivery"
    }
}

private struct StopMonitoringDelivery: Decodable {
    let monitoredStopVisit: [MonitoredStopVisit]?

    enum CodingKeys: String, CodingKey {
        case monitoredStopVisit = "MonitoredStopVisit"
    }
}

private struct MonitoredStopVisit: Decodable {
    let monitoredVehicleJourney: MonitoredVehicleJourney

    enum CodingKeys: String, CodingKey {
        case monitoredVehicleJourney = "MonitoredVehicleJourney"
    }
}

private struct MonitoredVehicleJourney: Decodable {
    let lineRef: LineRefValue
    let publishedLineName: [ValueWrapper]?
    let destinationName: [ValueWrapper]?
    let monitoredCall: MonitoredCall

    enum CodingKeys: String, CodingKey {
        case lineRef           = "LineRef"
        case publishedLineName = "PublishedLineName"
        case destinationName   = "DestinationName"
        case monitoredCall     = "MonitoredCall"
    }
}

/// `{ "value": "STIF:Line::C01742:" }`
private struct LineRefValue: Decodable {
    let value: String
}

/// Utilisé pour `PublishedLineName` et `DestinationName` (tableaux d'objets `{ "value": "..." }`).
private struct ValueWrapper: Decodable {
    let value: String
}

private struct MonitoredCall: Decodable {
    let aimedDepartureTime: Date?
    let expectedDepartureTime: Date?
    let departureStatus: String?

    enum CodingKeys: String, CodingKey {
        case aimedDepartureTime    = "AimedDepartureTime"
        case expectedDepartureTime = "ExpectedDepartureTime"
        case departureStatus       = "DepartureStatus"
    }
}
