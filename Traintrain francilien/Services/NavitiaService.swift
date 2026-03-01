import Foundation

// MARK: - Domain type

/// Un départ théorique issu de l'API Navitia v2 PRIM.
/// Codable pour la sérialisation en cache persistant.
public struct NavitiaDeparture: Sendable, Codable {
    public let lineId: String        // "line:IDFM:C01742" (Navitia format)
    public let direction: String     // destination affichée (ex: "Chartres")
    public let departureDate: Date   // heure de départ locale Paris
    public let tripId: String?       // vehicle_journey ID (appariement temps réel)
}

/// Un arrêt du parcours complet d'un vehicle_journey Navitia.
/// Utilisé par TrainTrackingView pour afficher toutes les gares du train.
public struct NavitiaStopTime: Sendable {
    public let stopId: String
    public let stopName: String
    public let arrivalDatetime: String?    // "YYYYMMddTHHmmss"
    public let departureDatetime: String   // "YYYYMMddTHHmmss"
    public let stopSequence: Int
}

// MARK: - Erreurs

public enum NavitiaError: LocalizedError {
    case apiKeyMissing
    case vehicleJourneyIdMissing
    case networkError(Error)
    case httpError(Int)
    case rateLimited          // 429
    case unauthorized         // 401
    case decodingFailed(Error)

    public var errorDescription: String? {
        switch self {
        case .apiKeyMissing:
            return "Clé API PRIM manquante."
        case .vehicleJourneyIdMissing:
            return "Identifiant du train non disponible pour ce départ."
        case .networkError(let e):
            return "Erreur réseau : \(e.localizedDescription)"
        case .httpError(let code):
            return "Erreur HTTP \(code)."
        case .rateLimited:
            return "Limite de débit atteinte (HTTP 429). Réessayez dans quelques secondes."
        case .unauthorized:
            return "Clé API invalide ou non autorisée (HTTP 401)."
        case .decodingFailed(let e):
            return "Impossible de décoder la réponse Navitia : \(e.localizedDescription)"
        }
    }
}

// URL de base Navitia v2 PRIM — définie au niveau fichier pour éviter les problèmes
// d'isolation d'acteur avec les propriétés statiques en Swift 6.
private let navitiaBaseURL = "https://prim.iledefrance-mobilites.fr/marketplace/v2/navitia"

// MARK: - NavitiaService

/// Client Navitia v2 pour l'API PRIM d'IDF Mobilités.
///
/// Fournit les horaires théoriques complets (grille journalière) sans télécharger
/// le zip GTFS. Compatible avec le quota 90 000 req/mois.
///
/// **Cache** : résultats conservés en mémoire et dans SwiftData (persistant).
/// Clé = stopAreaId + date du jour. Le cache est partagé entre LineDetailViewModel
/// et HomeViewModel via l'instance `.shared`.
public actor NavitiaService {

    public static let shared = NavitiaService()

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest  = 15
        cfg.timeoutIntervalForResource = 30
        return URLSession(configuration: cfg)
    }()

    /// Cache mémoire : clé = "stopAreaId_YYYYMMDD", valeur = résultats + timestamp.
    private var memoryCache: [String: (departures: [NavitiaDeparture], fetchedAt: Date)] = [:]
    private var persistentCache: DepartureCacheStore?
    private let cacheTTL: TimeInterval = 86_400 // 24h

    /// Configure le service avec un DepartureCacheStore pour le cache persistant.
    public func configure(with cacheStore: DepartureCacheStore) {
        self.persistentCache = cacheStore
    }

    // MARK: - API publique

    /// Retourne les prochains départs théoriques pour un arrêt (journée complète).
    ///
    /// - Parameters:
    ///   - gtfsStopId: stop_id GTFS IDFM (ex: "monomodalStopPlace:43047")
    ///   - apiKey: Clé API PRIM depuis le Keychain
    ///   - count: Nombre maximum de départs (défaut 50, max 1000)
    /// - Returns: Départs triés par heure croissante.
    /// - Throws: `NavitiaError`
    public func fetchDepartures(
        gtfsStopId: String,
        apiKey: String,
        count: Int = 50
    ) async throws -> [NavitiaDeparture] {
        guard !apiKey.isEmpty else { throw NavitiaError.apiKeyMissing }

        let stopAreaId = navitiaStopAreaId(from: gtfsStopId)
        let now = Date()
        let cacheKey = "\(stopAreaId)_\(calendarDay(from: now))"

        // Cache mémoire hit
        if let cached = memoryCache[cacheKey],
           now.timeIntervalSince(cached.fetchedAt) < cacheTTL {
            return cached.departures
        }

        // Cache persistant hit (non-expiré)
        if let persistentCache,
           let cached = try await persistentCache.fetch(key: cacheKey) {
            memoryCache[cacheKey] = (cached, now)
            return cached
        }

        // Réseau : fetch + store
        let encodedId = stopAreaId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? stopAreaId
        let path = "/stop_areas/\(encodedId)/departures"
        let url = try buildURL(path: path, queryItems: [
            URLQueryItem(name: "datetime", value: navitiaDatetime(from: now)),
            URLQueryItem(name: "count",    value: "\(count)"),
            URLQueryItem(name: "duration", value: "86400"),
        ])

        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data = try await performRequest(request)
        let response = try decodeResponse(from: data)

        let departures: [NavitiaDeparture] = response.departures.compactMap { item in
            let rawTime = item.stopDateTime.baseDepartureDatetime ?? item.stopDateTime.departureDatetime
            guard let departureDate = parseNavitiaDatetime(rawTime) else { return nil }

            let lineId = item.links?.first(where: { $0.type == "line" })?.id ?? ""
            let tripId = item.links?.first(where: { $0.type == "vehicle_journey" })?.id

            return NavitiaDeparture(
                lineId: lineId,
                direction: item.displayInformations.direction,
                departureDate: departureDate,
                tripId: tripId
            )
        }

        // Stocker dans les deux caches
        memoryCache[cacheKey] = (departures, now)
        if let persistentCache {
            try await persistentCache.store(key: cacheKey, departures: departures, date: now)
        }

        return departures
    }

    /// Récupère la liste des arrêts d'un vehicle_journey Navitia.
    /// Utilisé par TrainTrackingView pour afficher le parcours complet d'un train.
    public func fetchVehicleJourneyStops(
        vehicleJourneyId: String,
        apiKey: String
    ) async throws -> [NavitiaStopTime] {
        guard !apiKey.isEmpty else { throw NavitiaError.apiKeyMissing }
        guard !vehicleJourneyId.isEmpty else { throw NavitiaError.vehicleJourneyIdMissing }

        let encodedId = vehicleJourneyId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? vehicleJourneyId
        let path = "/vehicle_journeys/\(encodedId)"
        let url = try buildURL(path: path, queryItems: [])
        #if DEBUG
        print("[NavitiaService] fetchVehicleJourneyStops URL: \(url.absoluteString)")
        #endif

        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data = try await performRequest(request)
        let response = try decodeVehicleJourneyResponse(from: data)

        #if DEBUG
        print("[NavitiaService] vehicle_journeys count: \(response.vehicleJourneys.count), first stopTimes: \(response.vehicleJourneys.first?.stopTimes.count ?? 0)")
        #endif

        return response.vehicleJourneys.first?.stopTimes.enumerated().map { idx, st in
            NavitiaStopTime(
                stopId: st.stopPoint.id,
                stopName: st.stopPoint.name,
                arrivalDatetime: st.arrivalTime,
                departureDatetime: st.departureTime,
                stopSequence: st.stopSequence ?? (idx + 1)
            )
        } ?? []
    }

    /// Invalide le cache pour un arrêt donné (force un rechargement au prochain appel).
    public func invalidateCache(for gtfsStopId: String) {
        let stopAreaId = navitiaStopAreaId(from: gtfsStopId)
        let key = "\(stopAreaId)_\(calendarDay(from: Date()))"
        memoryCache.removeValue(forKey: key)
    }

    // MARK: - Conversion d'identifiants GTFS → Navitia

    /// Convertit un stop_id GTFS IDFM en stop_area_id Navitia.
    ///
    /// - `monomodalStopPlace:43047`  → `stop_area:IDFM:43047`
    /// - `stop_area:IDFM:43047`      → inchangé (déjà au bon format)
    nonisolated public func navitiaStopAreaId(from gtfsStopId: String) -> String {
        if gtfsStopId.hasPrefix("stop_area:IDFM:") { return gtfsStopId }
        // "monomodalStopPlace:43047" → "stop_area:IDFM:43047"
        if gtfsStopId.hasPrefix("monomodalStopPlace:") {
            let id = gtfsStopId.dropFirst("monomodalStopPlace:".count)
            return "stop_area:IDFM:\(id)"
        }
        // "StopPoint:IDFM:monomodalStopPlace:43047" → "stop_area:IDFM:43047"
        if gtfsStopId.hasPrefix("StopPoint:IDFM:monomodalStopPlace:") {
            let id = gtfsStopId.dropFirst("StopPoint:IDFM:monomodalStopPlace:".count)
            return "stop_area:IDFM:\(id)"
        }
        // "StopPoint:IDFM:SP:474145" → "stop_area:IDFM:474145" (quai → zone parente)
        if gtfsStopId.hasPrefix("StopPoint:IDFM:SP:") {
            let id = gtfsStopId.dropFirst("StopPoint:IDFM:SP:".count)
            return "stop_area:IDFM:\(id)"
        }
        // "StopPoint:IDFM:72881" → "stop_area:IDFM:72881"
        if gtfsStopId.hasPrefix("StopPoint:IDFM:") {
            let id = gtfsStopId.dropFirst("StopPoint:IDFM:".count)
            return "stop_area:IDFM:\(id)"
        }
        // "IDFM:72881" → "stop_area:IDFM:72881"
        if gtfsStopId.hasPrefix("IDFM:") {
            return "stop_area:\(gtfsStopId)"
        }
        #if DEBUG
        print("[NavitiaService] navitiaStopAreaId: format inconnu '\(gtfsStopId)' — retourné tel quel")
        #endif
        return gtfsStopId
    }

    /// Convertit un route_id GTFS IDFM en line_id Navitia.
    ///
    /// - `IDFM:C01742`      → `line:IDFM:C01742`
    /// - `line:IDFM:C01742` → inchangé (déjà au bon format)
    nonisolated public func navitiaLineId(from gtfsRouteId: String) -> String {
        if gtfsRouteId.hasPrefix("line:IDFM:") { return gtfsRouteId }
        if gtfsRouteId.hasPrefix("IDFM:")       { return "line:\(gtfsRouteId)" }
        return gtfsRouteId
    }

    // MARK: - Helpers privés

    private func buildURL(path: String, queryItems: [URLQueryItem]) throws -> URL {
        // URLComponents encode les ':' en '%3A' quand on passe le path dans le string complet.
        // Navitia exige des ':' littéraux dans le path (ex: stop_area:IDFM:72881).
        // On passe par percentEncodedPath pour éviter ce ré-encodage.
        guard var components = URLComponents(string: navitiaBaseURL) else {
            throw NavitiaError.httpError(0)
        }
        components.percentEncodedPath = (components.percentEncodedPath) + path
        components.queryItems = queryItems
        guard let url = components.url else {
            throw NavitiaError.httpError(0)
        }
        return url
    }

    private func performRequest(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw NavitiaError.networkError(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw NavitiaError.networkError(URLError(.badServerResponse))
        }

        switch http.statusCode {
        case 200...299:
            return data
        case 401:
            throw NavitiaError.unauthorized
        case 429:
            throw NavitiaError.rateLimited
        default:
            #if DEBUG
            let body = String(data: data, encoding: .utf8) ?? "<non-UTF8>"
            print("[NavitiaService] HTTP \(http.statusCode) — \(request.url?.absoluteString ?? "?")\n\(body)")
            #endif
            throw NavitiaError.httpError(http.statusCode)
        }
    }

    private func decodeResponse(from data: Data) throws -> NavitiaDeparturesResponse {
        do {
            return try JSONDecoder().decode(NavitiaDeparturesResponse.self, from: data)
        } catch {
            throw NavitiaError.decodingFailed(error)
        }
    }

    private func decodeVehicleJourneyResponse(from data: Data) throws -> NavitiaVehicleJourneyResponse {
        do {
            return try JSONDecoder().decode(NavitiaVehicleJourneyResponse.self, from: data)
        } catch {
            throw NavitiaError.decodingFailed(error)
        }
    }

    /// Formate une Date en chaîne Navitia "YYYYMMddTHHmmss" (heure locale Paris).
    nonisolated private func navitiaDatetime(from date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd'T'HHmmss"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Europe/Paris")
        return f.string(from: date)
    }

    /// Parse une chaîne Navitia "YYYYMMddTHHmmss" en Date (heure locale Paris).
    nonisolated private func parseNavitiaDatetime(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd'T'HHmmss"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Europe/Paris")
        return f.date(from: raw)
    }

    /// Retourne le jour courant au format "YYYYMMDD" (clé de cache).
    nonisolated private func calendarDay(from date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: date)
    }
}

// MARK: - Modèles Codable Navitia (privés)
// Structure de la réponse GET /stop_areas/{id}/departures

private struct NavitiaDeparturesResponse: Decodable {
    let departures: [NavitiaDepartureItem]
}

private struct NavitiaDepartureItem: Decodable {
    let displayInformations: NavitiaDisplayInfo
    let stopDateTime: NavitiaStopDateTime
    let links: [NavitiaLink]?

    enum CodingKeys: String, CodingKey {
        case displayInformations = "display_informations"
        case stopDateTime        = "stop_date_time"
        case links
    }
}

private struct NavitiaDisplayInfo: Decodable {
    let direction: String
    let label: String
}

private struct NavitiaStopDateTime: Decodable {
    /// Heure de départ temps réel (ou théorique si pas de RT).
    let departureDatetime: String
    /// Heure de départ théorique (grille de base). Préférée pour l'affichage.
    let baseDepartureDatetime: String?

    enum CodingKeys: String, CodingKey {
        case departureDatetime     = "departure_date_time"
        case baseDepartureDatetime = "base_departure_date_time"
    }
}

private struct NavitiaLink: Decodable {
    let id: String
    let type: String
}

// MARK: - Modèles Codable Vehicle Journey (privés)

private struct NavitiaVehicleJourneyResponse: Decodable {
    let vehicleJourneys: [NavitiaVehicleJourney]

    enum CodingKeys: String, CodingKey {
        case vehicleJourneys = "vehicle_journeys"
    }
}

private struct NavitiaVehicleJourney: Decodable {
    let id: String
    let stopTimes: [NavitiaVehicleStopTime]

    enum CodingKeys: String, CodingKey {
        case id
        case stopTimes = "stop_times"
    }
}

private struct NavitiaVehicleStopTime: Decodable {
    let stopPoint: NavitiaVehicleStopPoint
    let arrivalTime: String?
    let departureTime: String
    let stopSequence: Int?

    enum CodingKeys: String, CodingKey {
        case stopPoint    = "stop_point"
        case arrivalTime  = "arrival_time"
        case departureTime = "departure_time"
        case stopSequence = "stop_sequence"
    }
}

private struct NavitiaVehicleStopPoint: Decodable {
    let id: String
    let name: String
}
