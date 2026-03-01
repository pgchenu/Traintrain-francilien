import Foundation
import SwiftData
import Observation

@Observable
final class LineDetailViewModel {

    // MARK: - Types

    /// Un "départ" = un train avec son heure de départ et sa destination.
    struct Departure: Identifiable {
        let id: String          // tripId, unique par trip
        let tripId: String
        let headsign: String
        let missionCode: String?    // code mission Transilien 4 lettres (ex: "SOPA")
        let departureTime: String   // HH:MM:SS au format GTFS
        let arrivalTime: String?    // à la gare d'arrivée si segment défini (TODO Phase 2)
        var realTimeInfo: RealTimeInfo? = nil

        init(id: String, tripId: String, headsign: String, missionCode: String? = nil,
             departureTime: String, arrivalTime: String?, realTimeInfo: RealTimeInfo? = nil) {
            self.id = id
            self.tripId = tripId
            self.headsign = headsign
            self.missionCode = missionCode
            self.departureTime = departureTime
            self.arrivalTime = arrivalTime
            self.realTimeInfo = realTimeInfo
        }

        /// Heure de départ en minutes depuis minuit — utilisé pour le tri et le filtrage.
        /// Les heures GTFS peuvent dépasser 23:59 (ex: "25:30:00" pour un train de nuit)
        /// ce qui est intentionnel : on conserve la valeur brute pour un tri correct.
        var departureMinutes: Int {
            let parts = departureTime.split(separator: ":").map { Int($0) ?? 0 }
            guard parts.count >= 2 else { return 0 }
            return parts[0] * 60 + parts[1]
        }

        /// Heure formatée pour l'affichage (ex: "07:42").
        /// Applique un modulo 24 sur les heures GTFS > 23 (trains de nuit).
        var displayDepartureTime: String {
            let parts = departureTime.split(separator: ":").map { Int($0) ?? 0 }
            guard parts.count >= 2 else { return departureTime }
            let hours = parts[0] % 24
            let minutes = parts[1]
            return String(format: "%02d:%02d", hours, minutes)
        }

        /// Informations temps réel SIRI associées à ce départ.
        struct RealTimeInfo {
            let expectedDeparture: Date   // heure attendue SIRI
            let aimedDeparture: Date      // heure théorique SIRI
            let status: RealTimeDeparture.DepartureStatus
            let delayMinutes: Int?

            // Temps formaté HH:MM
            var displayExpectedTime: String {
                let f = DateFormatter()
                f.dateFormat = "HH:mm"
                return f.string(from: expectedDeparture)
            }

            var displayAimedTime: String {
                let f = DateFormatter()
                f.dateFormat = "HH:mm"
                return f.string(from: aimedDeparture)
            }
        }
    }

    // MARK: - État public

    private(set) var departures: [Departure] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String? = nil

    // MARK: - État temps réel

    private(set) var lastRealTimeFetch: Date? = nil
    private(set) var isRealTimeFetching = false
    private(set) var realTimeError: String? = nil
    private var refreshTask: Task<Void, Never>? = nil

    // MARK: - Calcul de l'heure courante

    /// Heure actuelle en minutes depuis minuit, pour filtrer les prochains départs.
    private var currentMinutes: Int {
        let calendar = Calendar.current
        let now = Date()
        let hours = calendar.component(.hour, from: now)
        let minutes = calendar.component(.minute, from: now)
        return hours * 60 + minutes
    }

    // MARK: - API publique

    /// Charge les départs depuis SwiftData pour un abonnement donné.
    /// Met à jour `departures`, `isLoading` et `errorMessage` de façon réactive.
    func loadDepartures(for subscription: Subscription, modelContext: ModelContext) async {
        isLoading = true
        errorMessage = nil

        do {
            let results = try await fetchDepartures(for: subscription, modelContext: modelContext)
            departures = results
        } catch {
            errorMessage = "Impossible de charger les horaires : \(error.localizedDescription)"
        }

        isLoading = false
    }

    /// Prochains départs filtrés à partir de l'heure actuelle.
    /// Retourne au maximum les départs dont l'heure de départ (en minutes depuis minuit)
    /// est supérieure ou égale à l'heure actuelle.
    var upcomingDepartures: [Departure] {
        let now = currentMinutes
        return departures.filter { $0.departureMinutes >= now }
    }

    /// Description de la fraîcheur des données temps réel (ex: "Temps réel • à l'instant").
    var freshnessDescription: String? {
        guard let last = lastRealTimeFetch else { return nil }
        let minutes = Int(Date().timeIntervalSince(last) / 60)
        if minutes == 0 { return "Temps réel • à l'instant" }
        return "Temps réel • il y a \(minutes) min"
    }

    // MARK: - Rafraîchissement temps réel

    /// Lance la boucle de rafraîchissement temps réel pour un abonnement.
    /// Annule et remplace toute boucle existante.
    func startRealTimeRefresh(for subscription: Subscription) {
        // Annuler la boucle précédente si elle existe
        refreshTask?.cancel()

        refreshTask = Task { [weak self] in
            guard let self else { return }

            while !Task.isCancelled {
                // Attendre la connectivité réseau avant de fetcher
                if !NetworkMonitor.shared.isConnected {
                    try? await Task.sleep(for: .seconds(5))
                    continue
                }

                await self.refreshRealTime(for: subscription)

                // Attendre l'intervalle configuré avant le prochain refresh
                // Task.sleep propage automatiquement CancellationError si la Task est annulée
                do {
                    try await Task.sleep(for: .seconds(Constants.API.refreshInterval))
                } catch {
                    // CancellationError : on sort de la boucle proprement
                    break
                }
            }
        }
    }

    /// Arrête la boucle de rafraîchissement temps réel.
    func stopRealTimeRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    // MARK: - Logique temps réel (privée)

    @MainActor
    private func refreshRealTime(for subscription: Subscription) async {
        let apiKey = Secrets.primAPIKey
        guard !apiKey.isEmpty else {
            realTimeError = "Clé API manquante. Relancer scripts/generate_secrets.py."
            return
        }

        // Mode "ligne complète" sans arrêt de départ : pas de fetch temps réel possible
        guard let fromStopId = subscription.fromStopId else {
            return
        }

        isRealTimeFetching = true
        realTimeError = nil

        do {
            let rtDepartures = try await PRIMService.shared.fetchNextDepartures(
                stopId: fromStopId,
                apiKey: apiKey
            )
            mergeRealTime(rtDepartures)
            lastRealTimeFetch = Date()
            CacheManager.shared.setLastFetch(for: fromStopId)
        } catch {
            realTimeError = error.localizedDescription
        }

        isRealTimeFetching = false
    }

    /// Fusionne les données temps réel SIRI dans la liste GTFS existante.
    /// Appariement par correspondance temporelle avec tolérance ±2 minutes.
    @MainActor
    private func mergeRealTime(_ realTimeDepartures: [RealTimeDeparture]) {
        let calendar = Calendar.current

        // Formatter pour comparer les heures HH:MM
        let hhmm = DateFormatter()
        hhmm.dateFormat = "HH:mm"

        var updatedDepartures = departures

        for rtd in realTimeDepartures {
            // Minutes depuis minuit de l'heure théorique SIRI
            let aimedComponents = calendar.dateComponents([.hour, .minute], from: rtd.aimedDeparture)
            let aimedMinutes = (aimedComponents.hour ?? 0) * 60 + (aimedComponents.minute ?? 0)

            // Chercher le Departure GTFS correspondant par correspondance temporelle ±2 min
            if let index = updatedDepartures.firstIndex(where: { departure in
                abs(departure.departureMinutes - aimedMinutes) <= 2
            }) {
                let effective = rtd.expectedDeparture ?? rtd.aimedDeparture
                updatedDepartures[index].realTimeInfo = Departure.RealTimeInfo(
                    expectedDeparture: effective,
                    aimedDeparture: rtd.aimedDeparture,
                    status: rtd.status,
                    delayMinutes: rtd.delayMinutes
                )
            }
        }

        // Réassigner déclenche la reactivité @Observable
        departures = updatedDepartures
    }

    // MARK: - Logique de fetch (privée)

    /// Récupère les départs depuis l'API Navitia pour un abonnement donné.
    /// Si `preferredRouteId` est nil et qu'un arrêt de destination existe, le résout
    /// automatiquement et le sauvegarde dans l'abonnement pour les prochains appels.
    private func fetchDepartures(for subscription: Subscription, modelContext: ModelContext) async throws -> [Departure] {
        guard let fromStopId = subscription.fromStopId else {
            throw NSError(domain: "LineDetailViewModel", code: -1, userInfo: [NSLocalizedDescriptionKey: "Arrêt de départ requis"])
        }

        let apiKey = Secrets.primAPIKey
        guard !apiKey.isEmpty else {
            throw NSError(domain: "LineDetailViewModel", code: -1, userInfo: [NSLocalizedDescriptionKey: "Clé API PRIM manquante. Relancer scripts/generate_secrets.py."])
        }

        let navDepartures = try await NavitiaService.shared.fetchDepartures(
            gtfsStopId: fromStopId,
            apiKey: apiKey,
            count: 200
        )

        let navLineId = NavitiaService.shared.navitiaLineId(from: subscription.lineId)
        var filtered = navDepartures.filter { $0.lineId == navLineId }

        // Résolution lazy du sens : si preferredRouteId est nil mais qu'on a une destination,
        // on tente de résoudre et on sauvegarde pour ne plus le refaire.
        var effectiveRouteId = subscription.preferredRouteId
        if effectiveRouteId == nil, let toStopId = subscription.toStopId, !toStopId.isEmpty {
            let resolved = await NavitiaService.shared.resolvePreferredRoute(
                lineId: subscription.lineId,
                fromStopId: fromStopId,
                toStopId: toStopId,
                apiKey: apiKey
            )
            if let r = resolved {
                effectiveRouteId = r
                subscription.preferredRouteId = r
                try? modelContext.save()
            }
        }

        // Filtrer par sens
        if let routeIds = effectiveRouteId, !routeIds.isEmpty {
            let validIds = Set(routeIds.split(separator: ",").map(String.init))
            let byRoute = filtered.filter { dep in dep.routeId.map { validIds.contains($0) } ?? false }
            if !byRoute.isEmpty { filtered = byRoute }
        }

        return filtered.map { dep in
            Departure(
                id: dep.tripId ?? "\(Int(dep.departureDate.timeIntervalSince1970))",
                tripId: dep.tripId ?? "",
                headsign: dep.direction,
                missionCode: dep.missionCode,
                departureTime: gtfsTimeString(from: dep.departureDate),
                arrivalTime: nil
            )
        }
    }

    /// Normalise un nom de gare pour comparaison entre GTFS et Navitia.
    /// - Minuscules, suppression des diacritiques, tirets → espaces, suppression des parenthèses.
    private func normalizeStationName(_ s: String) -> String {
        var result = s.lowercased()
        result = result.folding(options: .diacriticInsensitive, locale: .current)
        result = result.replacingOccurrences(of: "-", with: " ")
        if let regex = try? NSRegularExpression(pattern: "\\([^)]*\\)") {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }
        result = result.components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
        return result
    }

    /// Convertit une Date en chaîne "HH:MM:SS" compatible avec le format GTFS.
    private func gtfsTimeString(from date: Date) -> String {
        let cal = Calendar.current
        let h = cal.component(.hour,   from: date)
        let m = cal.component(.minute, from: date)
        let s = cal.component(.second, from: date)
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
}

// MARK: - Helper Set.chunked

private extension Set {
    /// Découpe le Set en tableaux de taille donnée, dans un ordre non garanti.
    /// Utilisé pour batching des requêtes SwiftData.
    func chunked(into size: Int) -> [[Element]] {
        var result: [[Element]] = []
        var chunk: [Element] = []
        for element in self {
            chunk.append(element)
            if chunk.count == size {
                result.append(chunk)
                chunk = []
            }
        }
        if !chunk.isEmpty { result.append(chunk) }
        return result
    }
}
