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

// URLs de base PRIM — définies au niveau fichier (au-dessus de l'acteur)
// pour éviter les problèmes d'isolation d'acteur avec Constants.API.primBaseURL en Swift 6.
// - SIRI Lite (stop-monitoring, general-message) : prim.iledefrance-mobilites.fr/marketplace
// - Temps réel ligne (line-reports) : api-iv.iledefrance-mobilites.fr/tr
private let primSIRIBaseURL = "https://prim.iledefrance-mobilites.fr/marketplace"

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

        let url = try await buildURL(base: primSIRIBaseURL, path: "/stop-monitoring", queryItems: [
            URLQueryItem(name: "MonitoringRef", value: siriMonitoringRef(from: stopId))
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

    /// Récupère les perturbations actives pour une ligne via l'endpoint GeneralMessage PRIM.
    ///
    /// Endpoint : GET /marketplace/general-message?LineRef={lineId}
    /// Header   : apikey: {apiKey}
    ///
    /// Deux formats de réponse sont tentés dans l'ordre :
    ///   1. `SituationExchangeDelivery` (format enrichi, si présent dans la réponse)
    ///   2. `GeneralMessageDelivery` (format principal de cet endpoint)
    ///
    /// En cas d'échec du parsing (format inconnu, réponse vide), retourne `[]`
    /// sans lever d'erreur — les perturbations sont non critiques pour l'UX.
    ///
    /// - Throws: `PRIMError.unauthorized` (401), `.rateLimited` (429),
    ///           `.httpError(code)` pour les autres codes non-2xx,
    ///           `.networkError` en cas d'absence de connectivité.
    public func fetchDisruptions(lineId: String, apiKey: String) async throws -> [DisruptionDTO] {
        guard !apiKey.isEmpty else { throw PRIMError.apiKeyMissing }

        let url = try await buildURL(base: primSIRIBaseURL, path: "/general-message", queryItems: [
            URLQueryItem(name: "LineRef", value: siriLineRef(from: lineId))
        ])

        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "apikey")

        let data = try await performRequest(request)

        // Tentative 1 : format SituationExchangeDelivery
        if let envelope = try? decoder.decode(SiriDisruptionEnvelope.self, from: data) {
            let situations = envelope.siri.serviceDelivery.situationExchangeDelivery?
                .first?
                .situations?
                .ptSituationElement ?? []

            if !situations.isEmpty {
                return situations.compactMap { mapSituation($0, lineId: lineId) }
            }
        }

        // Tentative 2 : format GeneralMessageDelivery (fallback)
        if let envelope = try? decoder.decode(SiriGeneralMessageEnvelope.self, from: data) {
            let messages = envelope.siri.serviceDelivery.generalMessageDelivery?
                .first?
                .infoMessage ?? []

            if !messages.isEmpty {
                return messages.compactMap { mapGeneralMessage($0, lineId: lineId) }
            }
        }

        // Aucun format reconnu → retour silencieux
        #if DEBUG
        let preview = String(data: data.prefix(500), encoding: .utf8) ?? "<non-UTF8>"
        print("[PRIMService] fetchDisruptions: aucun format reconnu pour lineId=\(lineId). Début réponse:\n\(preview)")
        #endif
        return []
    }

    // MARK: - Mapping SIRI SituationExchange → DisruptionDTO

    private func mapSituation(_ sit: PtSituationElement, lineId: String) -> DisruptionDTO? {
        guard let situationId = sit.situationNumber?.value else { return nil }

        let period    = sit.validityPeriod?.first
        let startDate = period?.startTime ?? Date()
        let endDate   = period?.endTime

        let title   = sit.summary?.first?.value ?? "Perturbation"
        let summary = sit.description?.first?.value ?? title
        let cause   = sit.keywords?.first?.value

        let effect: String?
        let consequence = sit.consequences?.consequence?.first
        effect = consequence?.condition

        let severity = resolveSeverity(
            siriSeverity: sit.severity,
            condition: consequence?.condition
        )

        return DisruptionDTO(
            disruptionId: situationId,
            lineId: lineId,
            title: title,
            summary: summary,
            cause: cause,
            effect: effect,
            severity: severity,
            startDate: startDate,
            endDate: endDate
        )
    }

    private func mapGeneralMessage(_ msg: InfoMessage, lineId: String) -> DisruptionDTO? {
        guard let situationId = msg.infoMessageIdentifier?.value else { return nil }

        let text  = msg.content?.message?.first?.messageText?.first?.value ?? "Perturbation"
        let until = msg.validUntilTime

        return DisruptionDTO(
            disruptionId: situationId,
            lineId: lineId,
            title: text,
            summary: text,
            cause: nil,
            effect: nil,
            severity: .disrupted, // Pas de sévérité dans GeneralMessage → orange par défaut
            startDate: Date(),
            endDate: until
        )
    }

    /// Calcule la sévérité en combinant le champ `Severity` SIRI et la `Condition` de la conséquence.
    ///
    /// Règles (ordre de priorité décroissant) :
    ///   - Condition "noService"                 → .interrupted
    ///   - Severity "serious" ou "verySerious"   → .interrupted
    ///   - Condition "normalService"             → .normal
    ///   - Condition "disrupted" ou severity quelconque → .disrupted
    ///   - Défaut                                → .disrupted (principe de précaution)
    private func resolveSeverity(siriSeverity: String?, condition: String?) -> DisruptionSeverity {
        if condition == "noService" { return .interrupted }
        if let sev = siriSeverity, ["serious", "verySerious"].contains(sev) { return .interrupted }
        if condition == "normalService" { return .normal }
        return .disrupted
    }

    // MARK: - Helpers privés

    private func buildURL(base: String, path: String, queryItems: [URLQueryItem]) throws -> URL {
        var components = URLComponents(string: base + path)
        components?.queryItems = queryItems
        guard let url = components?.url else {
            throw PRIMError.httpError(0)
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
            #if DEBUG
            let body = String(data: data, encoding: .utf8) ?? "<non-UTF8>"
            print("[PRIMService] HTTP \(http.statusCode) — URL: \(request.url?.absoluteString ?? "?")\n[PRIMService] Réponse: \(body)")
            #endif
            throw PRIMError.httpError(http.statusCode)
        }
    }

    // MARK: - Conversion d'identifiants GTFS → SIRI PRIM (format strict STIF)

    /// Convertit un stop_id GTFS IDFM en MonitoringRef SIRI PRIM au format STIF strict.
    ///
    /// Format cible : `STIF:StopArea:SP:{id}:` pour les gares (recommandé depuis mars 2025).
    ///
    /// Formats GTFS IDFM rencontrés :
    ///   - `monomodalStopPlace:43047`                → `STIF:StopArea:SP:43047:`
    ///   - `StopPoint:IDFM:SP:474145`                → `STIF:StopPoint:Q:474145:`
    ///   - `StopPoint:IDFM:monomodalStopPlace:43047` → `STIF:StopArea:SP:43047:`
    ///
    /// Si le format est inconnu, le stopId est renvoyé tel quel (fail-safe).
    nonisolated func siriMonitoringRef(from gtfsStopId: String) -> String {
        // Cas 0 : "stop_area:IDFM:43047" (format Navitia) → "STIF:StopArea:SP:43047:"
        if gtfsStopId.hasPrefix("stop_area:IDFM:") {
            let id = gtfsStopId.dropFirst("stop_area:IDFM:".count)
            return "STIF:StopArea:SP:\(id):"
        }
        // Cas 1 : "monomodalStopPlace:43047" → "STIF:StopArea:SP:43047:"
        if gtfsStopId.hasPrefix("monomodalStopPlace:") {
            let id = gtfsStopId.dropFirst("monomodalStopPlace:".count)
            return "STIF:StopArea:SP:\(id):"
        }
        // Cas 2 : "StopPoint:IDFM:monomodalStopPlace:43047" → "STIF:StopArea:SP:43047:"
        if gtfsStopId.hasPrefix("StopPoint:IDFM:monomodalStopPlace:") {
            let id = gtfsStopId.dropFirst("StopPoint:IDFM:monomodalStopPlace:".count)
            return "STIF:StopArea:SP:\(id):"
        }
        // Cas 3 : "StopPoint:IDFM:SP:474145" → "STIF:StopPoint:Q:474145:" (quai spécifique)
        if gtfsStopId.hasPrefix("StopPoint:IDFM:SP:") {
            let id = gtfsStopId.dropFirst("StopPoint:IDFM:SP:".count)
            return "STIF:StopPoint:Q:\(id):"
        }
        // Cas 4 : "StopPoint:IDFM:43047" → "STIF:StopArea:SP:43047:"
        if gtfsStopId.hasPrefix("StopPoint:IDFM:") {
            let id = gtfsStopId.dropFirst("StopPoint:IDFM:".count)
            return "STIF:StopArea:SP:\(id):"
        }
        // Cas 5 : "IDFM:72881" → "STIF:StopArea:SP:72881:"
        if gtfsStopId.hasPrefix("IDFM:") {
            let id = gtfsStopId.dropFirst("IDFM:".count)
            return "STIF:StopArea:SP:\(id):"
        }
        // Format inconnu — retour tel quel, le log debug permettra de diagnostiquer
        return gtfsStopId
    }

    /// Convertit un route_id GTFS IDFM en LineRef SIRI PRIM au format STIF strict.
    ///
    /// Format cible : `STIF:Line::{code}:` (ex: `STIF:Line::C01742:`).
    ///
    /// Formats GTFS IDFM rencontrés :
    ///   - `IDFM:C01742` → `STIF:Line::C01742:`
    ///   - `C01742`      → `STIF:Line::C01742:`
    ///
    /// Si le format est inconnu, le lineId est renvoyé tel quel.
    nonisolated func siriLineRef(from gtfsRouteId: String) -> String {
        // Déjà au format STIF strict
        if gtfsRouteId.hasPrefix("STIF:Line::") { return gtfsRouteId }
        // "IDFM:C01742" → "STIF:Line::C01742:"
        if gtfsRouteId.hasPrefix("IDFM:") {
            let code = gtfsRouteId.dropFirst("IDFM:".count)
            return "STIF:Line::\(code):"
        }
        // "C01742" (sans préfixe) → "STIF:Line::C01742:"
        if !gtfsRouteId.contains(":") {
            return "STIF:Line::\(gtfsRouteId):"
        }
        return gtfsRouteId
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

private nonisolated struct SiriEnvelope: Decodable {
    let siri: ServiceWrapper

    enum CodingKeys: String, CodingKey {
        case siri = "Siri"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        siri = try container.decode(ServiceWrapper.self, forKey: .siri)
    }
}

private nonisolated struct ServiceWrapper: Decodable {
    let serviceDelivery: ServiceDelivery

    enum CodingKeys: String, CodingKey {
        case serviceDelivery = "ServiceDelivery"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        serviceDelivery = try container.decode(ServiceDelivery.self, forKey: .serviceDelivery)
    }
}

private nonisolated struct ServiceDelivery: Decodable {
    let responseTimestamp: Date?
    let stopMonitoringDelivery: [StopMonitoringDelivery]

    enum CodingKeys: String, CodingKey {
        case responseTimestamp      = "ResponseTimestamp"
        case stopMonitoringDelivery = "StopMonitoringDelivery"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        responseTimestamp = try container.decodeIfPresent(Date.self, forKey: .responseTimestamp)
        stopMonitoringDelivery = try container.decode([StopMonitoringDelivery].self, forKey: .stopMonitoringDelivery)
    }
}

private nonisolated struct StopMonitoringDelivery: Decodable {
    let monitoredStopVisit: [MonitoredStopVisit]?

    enum CodingKeys: String, CodingKey {
        case monitoredStopVisit = "MonitoredStopVisit"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        monitoredStopVisit = try container.decodeIfPresent([MonitoredStopVisit].self, forKey: .monitoredStopVisit)
    }
}

private nonisolated struct MonitoredStopVisit: Decodable {
    let monitoredVehicleJourney: MonitoredVehicleJourney

    enum CodingKeys: String, CodingKey {
        case monitoredVehicleJourney = "MonitoredVehicleJourney"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        monitoredVehicleJourney = try container.decode(MonitoredVehicleJourney.self, forKey: .monitoredVehicleJourney)
    }
}

private nonisolated struct MonitoredVehicleJourney: Decodable {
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

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lineRef = try container.decode(LineRefValue.self, forKey: .lineRef)
        publishedLineName = try container.decodeIfPresent([ValueWrapper].self, forKey: .publishedLineName)
        destinationName = try container.decodeIfPresent([ValueWrapper].self, forKey: .destinationName)
        monitoredCall = try container.decode(MonitoredCall.self, forKey: .monitoredCall)
    }
}

/// `{ "value": "STIF:Line::C01742:" }`
private nonisolated struct LineRefValue: Decodable {
    let value: String

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        value = try container.decode(String.self, forKey: .value)
    }

    enum CodingKeys: String, CodingKey {
        case value
    }
}

/// Utilisé pour `PublishedLineName` et `DestinationName` (tableaux d'objets `{ "value": "..." }`).
private nonisolated struct ValueWrapper: Decodable {
    let value: String

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        value = try container.decode(String.self, forKey: .value)
    }

    enum CodingKeys: String, CodingKey {
        case value
    }
}

private nonisolated struct MonitoredCall: Decodable {
    let aimedDepartureTime: Date?
    let expectedDepartureTime: Date?
    let departureStatus: String?

    enum CodingKeys: String, CodingKey {
        case aimedDepartureTime    = "AimedDepartureTime"
        case expectedDepartureTime = "ExpectedDepartureTime"
        case departureStatus       = "DepartureStatus"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        aimedDepartureTime = try container.decodeIfPresent(Date.self, forKey: .aimedDepartureTime)
        expectedDepartureTime = try container.decodeIfPresent(Date.self, forKey: .expectedDepartureTime)
        departureStatus = try container.decodeIfPresent(String.self, forKey: .departureStatus)
    }
}

// MARK: - DTO Phase 3 (perturbations)

/// Données de perturbation brutes issues de PRIM, transférées entre `PRIMService` (actor)
/// et `DisruptionService` (@MainActor). Immuable et Sendable pour la sécurité des acteurs.
public struct DisruptionDTO: Sendable {
    public let disruptionId: String
    public let lineId: String
    public let title: String
    public let summary: String
    public let cause: String?
    public let effect: String?
    public let severity: DisruptionSeverity
    public let startDate: Date
    public let endDate: Date?
}

// MARK: - Modèles Codable SIRI SituationExchange (privés)
// Structure attendue : Siri.ServiceDelivery.SituationExchangeDelivery[].Situations.PtSituationElement[]

private nonisolated struct SiriDisruptionEnvelope: Decodable {
    let siri: DisruptionServiceWrapper

    enum CodingKeys: String, CodingKey {
        case siri = "Siri"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        siri = try container.decode(DisruptionServiceWrapper.self, forKey: .siri)
    }
}

private nonisolated struct DisruptionServiceWrapper: Decodable {
    let serviceDelivery: DisruptionServiceDelivery

    enum CodingKeys: String, CodingKey {
        case serviceDelivery = "ServiceDelivery"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        serviceDelivery = try container.decode(DisruptionServiceDelivery.self, forKey: .serviceDelivery)
    }
}

private nonisolated struct DisruptionServiceDelivery: Decodable {
    let situationExchangeDelivery: [SituationExchangeDelivery]?
    let generalMessageDelivery: [GeneralMessageDelivery]?

    enum CodingKeys: String, CodingKey {
        case situationExchangeDelivery = "SituationExchangeDelivery"
        case generalMessageDelivery    = "GeneralMessageDelivery"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        situationExchangeDelivery = try container.decodeIfPresent([SituationExchangeDelivery].self, forKey: .situationExchangeDelivery)
        generalMessageDelivery = try container.decodeIfPresent([GeneralMessageDelivery].self, forKey: .generalMessageDelivery)
    }
}

private nonisolated struct SituationExchangeDelivery: Decodable {
    let situations: SituationsWrapper?

    enum CodingKeys: String, CodingKey {
        case situations = "Situations"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        situations = try container.decodeIfPresent(SituationsWrapper.self, forKey: .situations)
    }
}

private nonisolated struct SituationsWrapper: Decodable {
    let ptSituationElement: [PtSituationElement]?

    enum CodingKeys: String, CodingKey {
        case ptSituationElement = "PtSituationElement"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ptSituationElement = try container.decodeIfPresent([PtSituationElement].self, forKey: .ptSituationElement)
    }
}

private nonisolated struct PtSituationElement: Decodable {
    let situationNumber: ValueWrapper?
    let validityPeriod: [ValidityPeriod]?
    let summary: [ValueWrapper]?
    let description: [ValueWrapper]?
    let keywords: [ValueWrapper]?
    let severity: String?
    let consequences: ConsequencesWrapper?

    enum CodingKeys: String, CodingKey {
        case situationNumber = "SituationNumber"
        case validityPeriod  = "ValidityPeriod"
        case summary         = "Summary"
        case description     = "Description"
        case keywords        = "Keywords"
        case severity        = "Severity"
        case consequences    = "Consequences"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        situationNumber = try container.decodeIfPresent(ValueWrapper.self, forKey: .situationNumber)
        validityPeriod = try container.decodeIfPresent([ValidityPeriod].self, forKey: .validityPeriod)
        summary = try container.decodeIfPresent([ValueWrapper].self, forKey: .summary)
        description = try container.decodeIfPresent([ValueWrapper].self, forKey: .description)
        keywords = try container.decodeIfPresent([ValueWrapper].self, forKey: .keywords)
        severity = try container.decodeIfPresent(String.self, forKey: .severity)
        consequences = try container.decodeIfPresent(ConsequencesWrapper.self, forKey: .consequences)
    }
}

private nonisolated struct ValidityPeriod: Decodable {
    let startTime: Date?
    let endTime: Date?

    enum CodingKeys: String, CodingKey {
        case startTime = "StartTime"
        case endTime   = "EndTime"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        startTime = try container.decodeIfPresent(Date.self, forKey: .startTime)
        endTime = try container.decodeIfPresent(Date.self, forKey: .endTime)
    }
}

private nonisolated struct ConsequencesWrapper: Decodable {
    let consequence: [Consequence]?

    enum CodingKeys: String, CodingKey {
        case consequence = "Consequence"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        consequence = try container.decodeIfPresent([Consequence].self, forKey: .consequence)
    }
}

private nonisolated struct Consequence: Decodable {
    let condition: String?

    enum CodingKeys: String, CodingKey {
        case condition = "Condition"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        condition = try container.decodeIfPresent(String.self, forKey: .condition)
    }
}

// MARK: - Modèles Codable SIRI GeneralMessage (fallback)
// Structure : Siri.ServiceDelivery.GeneralMessageDelivery[].InfoMessage[]

private nonisolated struct SiriGeneralMessageEnvelope: Decodable {
    let siri: GeneralMessageServiceWrapper

    enum CodingKeys: String, CodingKey {
        case siri = "Siri"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        siri = try container.decode(GeneralMessageServiceWrapper.self, forKey: .siri)
    }
}

private nonisolated struct GeneralMessageServiceWrapper: Decodable {
    let serviceDelivery: GeneralMessageServiceDelivery

    enum CodingKeys: String, CodingKey {
        case serviceDelivery = "ServiceDelivery"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        serviceDelivery = try container.decode(GeneralMessageServiceDelivery.self, forKey: .serviceDelivery)
    }
}

private nonisolated struct GeneralMessageServiceDelivery: Decodable {
    let generalMessageDelivery: [GeneralMessageDelivery]?

    enum CodingKeys: String, CodingKey {
        case generalMessageDelivery = "GeneralMessageDelivery"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        generalMessageDelivery = try container.decodeIfPresent([GeneralMessageDelivery].self, forKey: .generalMessageDelivery)
    }
}

private nonisolated struct GeneralMessageDelivery: Decodable {
    let infoMessage: [InfoMessage]?

    enum CodingKeys: String, CodingKey {
        case infoMessage = "InfoMessage"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        infoMessage = try container.decodeIfPresent([InfoMessage].self, forKey: .infoMessage)
    }
}

private nonisolated struct InfoMessage: Decodable {
    let infoMessageIdentifier: ValueWrapper?
    let validUntilTime: Date?
    let content: InfoContent?

    enum CodingKeys: String, CodingKey {
        case infoMessageIdentifier = "InfoMessageIdentifier"
        case validUntilTime        = "ValidUntilTime"
        case content               = "Content"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        infoMessageIdentifier = try container.decodeIfPresent(ValueWrapper.self, forKey: .infoMessageIdentifier)
        validUntilTime = try container.decodeIfPresent(Date.self, forKey: .validUntilTime)
        content = try container.decodeIfPresent(InfoContent.self, forKey: .content)
    }
}

private nonisolated struct InfoContent: Decodable {
    let message: [InfoMessageBlock]?

    enum CodingKeys: String, CodingKey {
        case message = "Message"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        message = try container.decodeIfPresent([InfoMessageBlock].self, forKey: .message)
    }
}

private nonisolated struct InfoMessageBlock: Decodable {
    let messageText: [ValueWrapper]?

    enum CodingKeys: String, CodingKey {
        case messageText = "MessageText"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        messageText = try container.decodeIfPresent([ValueWrapper].self, forKey: .messageText)
    }
}
