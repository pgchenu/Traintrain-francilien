import Foundation

// MARK: - Domain type

/// Un départ théorique issu de l'API Navitia v2 PRIM.
/// Codable pour la sérialisation en cache persistant.
public struct NavitiaDeparture: Sendable, Codable {
    public let lineId: String        // "line:IDFM:C01742" (Navitia format)
    public let routeId: String?      // "route:IDFM:..." — sens unique de circulation
    public let direction: String     // destination affichée (ex: "Saint-Nom-la-Bretèche...")
    public let missionCode: String?  // code mission Transilien 4 lettres (ex: "SOPA", "VOLA")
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
    case authenticationFailed
    case vehicleJourneyIdMissing
    case networkError(Error)
    case httpError(Int)
    case rateLimited          // 429
    case unauthorized         // 401
    case decodingFailed(Error)

    public var errorDescription: String? {
        switch self {
        case .authenticationFailed:
            return "Authentification backend échouée."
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

    private nonisolated let navitiaBaseURL = Constants.Backend.baseURL + Constants.Backend.navitiaPath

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
    func configure(with cacheStore: DepartureCacheStore) {
        self.persistentCache = cacheStore
    }

    // MARK: - API publique

    /// Retourne les prochains départs théoriques pour un arrêt (journée complète).
    ///
    /// - Parameters:
    ///   - gtfsStopId: stop_id GTFS IDFM (ex: "monomodalStopPlace:43047")
    ///   Auth via AppAttestService (token Bearer automatique).
    ///   - count: Nombre maximum de départs (défaut 200, max 1000)
    ///   - fromDatetime: Date de début pour pagination (nil = maintenant).
    ///     Quand non-nil, le cache est ignoré (requête réseau directe).
    /// - Returns: Départs triés par heure croissante.
    /// - Throws: `NavitiaError`
    public func fetchDepartures(
        gtfsStopId: String,
        count: Int = 200,
        fromDatetime: Date? = nil
    ) async throws -> [NavitiaDeparture] {
        let stopAreaId = navitiaStopAreaId(from: gtfsStopId)
        let requestDatetime = fromDatetime ?? Date()
        let now = Date()

        // Pagination : pas de cache, requête directe
        let isPagination = fromDatetime != nil

        if !isPagination {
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
        }

        // Réseau : fetch + store
        let encodedId = stopAreaId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? stopAreaId
        let path = "/stop_areas/\(encodedId)/departures"
        let url = try buildURL(path: path, queryItems: [
            URLQueryItem(name: "datetime", value: navitiaDatetime(from: requestDatetime)),
            URLQueryItem(name: "count",    value: "\(count)"),
            URLQueryItem(name: "duration", value: "43200"),
        ])

        var request = URLRequest(url: url)
        try await applyAuth(&request)
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data = try await performRequest(request)
        let response = try decodeResponse(from: data)

        let departures: [NavitiaDeparture] = response.departures.compactMap { item in
            let rawTime = item.stopDateTime.baseDepartureDatetime ?? item.stopDateTime.departureDatetime
            guard let departureDate = parseNavitiaDatetime(rawTime) else { return nil }

            let lineId = item.links?.first(where: { $0.type == "line" })?.id ?? ""
            let routeId = item.links?.first(where: { $0.type == "route" })?.id
            let tripId = item.links?.first(where: { $0.type == "vehicle_journey" })?.id

            return NavitiaDeparture(
                lineId: lineId,
                routeId: routeId,
                direction: item.displayInformations.direction,
                missionCode: item.displayInformations.headsign,
                departureDate: departureDate,
                tripId: tripId
            )
        }

        // Stocker dans les deux caches (seulement pour la requête initiale)
        if !isPagination {
            let cacheKey = "\(stopAreaId)_\(calendarDay(from: now))"
            memoryCache[cacheKey] = (departures, now)
            if let persistentCache {
                try await persistentCache.store(key: cacheKey, departures: departures, date: now)
            }
        }

        return departures
    }

    /// Récupère la liste des arrêts d'un vehicle_journey Navitia.
    /// Utilisé par TrainTrackingView pour afficher le parcours complet d'un train.
    public func fetchVehicleJourneyStops(
        vehicleJourneyId: String
    ) async throws -> [NavitiaStopTime] {
        guard !vehicleJourneyId.isEmpty else { throw NavitiaError.vehicleJourneyIdMissing }

        // Les IDs SNCF/Transilien retournés par /departures en temps réel contiennent
        // un suffixe ":RealTime:<uuid>" (ou ":Adapted:<uuid>") qui n'est pas requêtable
        // via /vehicle_journeys/. On le retire pour obtenir l'ID de base stable.
        let cleanedId = stripRealtimeSuffix(vehicleJourneyId)
        let encodedId = cleanedId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cleanedId
        let path = "/vehicle_journeys/\(encodedId)"
        let url = try buildURL(path: path, queryItems: [])
        #if DEBUG
        print("[NavitiaService] fetchVehicleJourneyStops URL: \(url.absoluteString)")
        #endif

        var request = URLRequest(url: url)
        try await applyAuth(&request)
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

    /// Détermine les `route_id` Navitia correspondant au sens voulu.
    ///
    /// Retourne une chaîne séparée par virgules de tous les route_id valides (souvent 1, parfois 2+
    /// pour des lignes avec plusieurs branches partageant le même tronçon).
    ///
    /// Algorithme : pour chaque route de la ligne, on vérifie que :
    ///   1. La route contient à la fois `fromStopId` et `toStopId`
    ///   2. `toStop` est géographiquement PLUS PROCHE du terminus que `fromStop`
    ///      → garantit que le train passe par `toStop` en allant de `fromStop` vers le terminus.
    ///
    /// Les stop_areas Navitia sont en ordre alphabétique (pas route) — d'où l'utilisation
    /// des coordonnées géographiques.
    public func resolvePreferredRoute(lineId: String, fromStopId: String, toStopId: String) async -> String? {
        let navLineId  = navitiaLineId(from: lineId)
        let fromAreaId = navitiaStopAreaId(from: fromStopId)
        let toAreaId   = navitiaStopAreaId(from: toStopId)

        var matching: [String] = []

        do {
            let routes = try await fetchRoutesWithTerminus(lineId: navLineId)
            for route in routes {
                let stops = try await fetchStopAreaCoords(forRoute: route.id)

                guard let fromCoord = stops[fromAreaId],
                      let toCoord   = stops[toAreaId] else { continue }

                // Le bon sens : toStop plus proche du terminus que fromStop
                let distFrom = haversineKm(fromCoord, route.terminus)
                let distTo   = haversineKm(toCoord,   route.terminus)
                if distTo < distFrom {
                    matching.append(route.id)
                }
            }
        } catch {
            #if DEBUG
            print("[NavitiaService] resolvePreferredRoute error: \(error)")
            #endif
        }

        guard !matching.isEmpty else { return nil }
        return matching.joined(separator: ",")
    }

    /// Invalide le cache pour un arrêt donné (force un rechargement au prochain appel).
    public func invalidateCache(for gtfsStopId: String) {
        let stopAreaId = navitiaStopAreaId(from: gtfsStopId)
        let key = "\(stopAreaId)_\(calendarDay(from: Date()))"
        memoryCache.removeValue(forKey: key)
    }

    // MARK: - Résolution de route (sens)

    private struct RouteInfo {
        let id: String
        let terminus: (lat: Double, lon: Double)
    }

    /// Retourne les routes d'une ligne avec les coordonnées de leur terminus.
    private func fetchRoutesWithTerminus(lineId: String) async throws -> [RouteInfo] {
        let encodedId = lineId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? lineId
        let url = try buildURL(path: "/lines/\(encodedId)/routes", queryItems: [
            URLQueryItem(name: "count", value: "30"),
        ])
        var request = URLRequest(url: url)
        try await applyAuth(&request)

        let data = try await performRequest(request)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let routes = json["routes"] as? [[String: Any]] else { return [] }

        return routes.compactMap { r -> RouteInfo? in
            guard let id = r["id"] as? String else { return nil }
            let coord = ((r["direction"] as? [String: Any])?["stop_area"] as? [String: Any])?["coord"] as? [String: Any]
            let lat = Double(coord?["lat"] as? String ?? "") ?? 0
            let lon = Double(coord?["lon"] as? String ?? "") ?? 0
            guard lat != 0 || lon != 0 else { return nil }
            return RouteInfo(id: id, terminus: (lat: lat, lon: lon))
        }
    }

    /// Retourne les stop_areas d'une route avec leurs coordonnées géographiques.
    private func fetchStopAreaCoords(forRoute routeId: String) async throws -> [String: (lat: Double, lon: Double)] {
        let encodedId = routeId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? routeId
        let url = try buildURL(path: "/routes/\(encodedId)/stop_areas", queryItems: [
            URLQueryItem(name: "count", value: "200"),
        ])
        var request = URLRequest(url: url)
        try await applyAuth(&request)

        let data = try await performRequest(request)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let areas = json["stop_areas"] as? [[String: Any]] else { return [:] }

        var result: [String: (lat: Double, lon: Double)] = [:]
        for area in areas {
            guard let id    = area["id"] as? String,
                  let coord = area["coord"] as? [String: Any],
                  let lat   = Double(coord["lat"] as? String ?? ""),
                  let lon   = Double(coord["lon"] as? String ?? "") else { continue }
            result[id] = (lat: lat, lon: lon)
        }
        return result
    }

    /// Distance en km entre deux points (Haversine, précision suffisante pour ~100 km).
    nonisolated private func haversineKm(
        _ a: (lat: Double, lon: Double),
        _ b: (lat: Double, lon: Double)
    ) -> Double {
        let R = 6_371.0
        let dLat = (b.lat - a.lat) * .pi / 180
        let dLon = (b.lon - a.lon) * .pi / 180
        let sinLat = sin(dLat / 2), sinLon = sin(dLon / 2)
        let c = 2 * asin(sqrt(sinLat * sinLat + cos(a.lat * .pi / 180) * cos(b.lat * .pi / 180) * sinLon * sinLon))
        return R * c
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

    /// Retire les suffixes ":RealTime:<uuid>" ou ":Adapted:<uuid>" des vehicle_journey IDs
    /// SNCF/Transilien pour obtenir un ID stable requêtable via /vehicle_journeys/.
    nonisolated private func stripRealtimeSuffix(_ vjId: String) -> String {
        for marker in [":RealTime:", ":Adapted:"] {
            if let range = vjId.range(of: marker) {
                return String(vjId[..<range.lowerBound])
            }
        }
        return vjId
    }

    private func applyAuth(_ request: inout URLRequest) async throws {
        let token = try await AppAttestService.shared.validToken()
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    }

    nonisolated private func buildURL(path: String, queryItems: [URLQueryItem]) throws -> URL {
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

private nonisolated struct NavitiaDeparturesResponse: Decodable {
    let departures: [NavitiaDepartureItem]

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        departures = try container.decode([NavitiaDepartureItem].self, forKey: .departures)
    }

    enum CodingKeys: String, CodingKey {
        case departures
    }
}

private nonisolated struct NavitiaDepartureItem: Decodable {
    let displayInformations: NavitiaDisplayInfo
    let stopDateTime: NavitiaStopDateTime
    let links: [NavitiaLink]?

    enum CodingKeys: String, CodingKey {
        case displayInformations = "display_informations"
        case stopDateTime        = "stop_date_time"
        case links
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        displayInformations = try container.decode(NavitiaDisplayInfo.self, forKey: .displayInformations)
        stopDateTime = try container.decode(NavitiaStopDateTime.self, forKey: .stopDateTime)
        links = try container.decodeIfPresent([NavitiaLink].self, forKey: .links)
    }
}

private nonisolated struct NavitiaDisplayInfo: Decodable {
    let direction: String
    let label: String
    let headsign: String?   // code mission 4 lettres (ex: "SOPA") — présent sur les Transilien

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        direction = try container.decode(String.self, forKey: .direction)
        label     = try container.decode(String.self, forKey: .label)
        headsign  = try container.decodeIfPresent(String.self, forKey: .headsign)
    }

    enum CodingKeys: String, CodingKey {
        case direction, label, headsign
    }
}

private nonisolated struct NavitiaStopDateTime: Decodable {
    /// Heure de départ temps réel (ou théorique si pas de RT).
    let departureDatetime: String
    /// Heure de départ théorique (grille de base). Préférée pour l'affichage.
    let baseDepartureDatetime: String?

    enum CodingKeys: String, CodingKey {
        case departureDatetime     = "departure_date_time"
        case baseDepartureDatetime = "base_departure_date_time"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        departureDatetime = try container.decode(String.self, forKey: .departureDatetime)
        baseDepartureDatetime = try container.decodeIfPresent(String.self, forKey: .baseDepartureDatetime)
    }
}

private nonisolated struct NavitiaLink: Decodable {
    let id: String
    let type: String

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        type = try container.decode(String.self, forKey: .type)
    }

    enum CodingKeys: String, CodingKey {
        case id, type
    }
}

// MARK: - Modèles Codable Vehicle Journey (privés)

private nonisolated struct NavitiaVehicleJourneyResponse: Decodable {
    let vehicleJourneys: [NavitiaVehicleJourney]

    enum CodingKeys: String, CodingKey {
        case vehicleJourneys = "vehicle_journeys"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        vehicleJourneys = try container.decode([NavitiaVehicleJourney].self, forKey: .vehicleJourneys)
    }
}

private nonisolated struct NavitiaVehicleJourney: Decodable {
    let id: String
    let stopTimes: [NavitiaVehicleStopTime]

    enum CodingKeys: String, CodingKey {
        case id
        case stopTimes = "stop_times"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        stopTimes = try container.decode([NavitiaVehicleStopTime].self, forKey: .stopTimes)
    }
}

private nonisolated struct NavitiaVehicleStopTime: Decodable {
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

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stopPoint = try container.decode(NavitiaVehicleStopPoint.self, forKey: .stopPoint)
        arrivalTime = try container.decodeIfPresent(String.self, forKey: .arrivalTime)
        departureTime = try container.decode(String.self, forKey: .departureTime)
        stopSequence = try container.decodeIfPresent(Int.self, forKey: .stopSequence)
    }
}

private nonisolated struct NavitiaVehicleStopPoint: Decodable {
    let id: String
    let name: String

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
    }

    enum CodingKeys: String, CodingKey {
        case id, name
    }
}
