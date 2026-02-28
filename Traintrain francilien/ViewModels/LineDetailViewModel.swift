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
        let departureTime: String   // HH:MM:SS au format GTFS
        let arrivalTime: String?    // à la gare d'arrivée si segment défini (TODO Phase 2)
        var realTimeInfo: RealTimeInfo? = nil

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
            let results = try await fetchDepartures(
                lineId: subscription.lineId,
                fromStopId: subscription.fromStopId,
                toStopId: subscription.toStopId,
                modelContext: modelContext
            )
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
        // Récupérer la clé API depuis le Keychain
        guard let apiKey = await KeychainService.shared.getPRIMApiKey() else {
            realTimeError = "Clé API manquante. Configure-la dans Paramètres."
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

    private func fetchDepartures(
        lineId: String,
        fromStopId: String?,
        toStopId: String?,
        modelContext: ModelContext
    ) async throws -> [Departure] {

        if let fromStopId = fromStopId {
            // Mode "segment gare-à-gare" : utiliser Navitia v2 pour les horaires théoriques.
            // Fallback sur SwiftData si pas de clé API ou erreur réseau.
            if let apiKey = await KeychainService.shared.getPRIMApiKey(), !apiKey.isEmpty {
                do {
                    let navDepartures = try await NavitiaService.shared.fetchDepartures(
                        gtfsStopId: fromStopId,
                        apiKey: apiKey,
                        count: 200
                    )
                    let navLineId = NavitiaService.shared.navitiaLineId(from: lineId)
                    let filtered = navDepartures.filter { $0.lineId == navLineId }
                    if !filtered.isEmpty {
                        return filtered.map { dep in
                            Departure(
                                id: dep.tripId ?? "\(Int(dep.departureDate.timeIntervalSince1970))",
                                tripId: dep.tripId ?? "",
                                headsign: dep.direction,
                                departureTime: gtfsTimeString(from: dep.departureDate),
                                arrivalTime: nil
                            )
                        }
                    }
                    // Résultats vides après filtrage par ligne → fallback SwiftData
                } catch {
                    // Erreur Navitia → fallback SwiftData
                    #if DEBUG
                    print("[LineDetailViewModel] Navitia error, fallback SwiftData: \(error.localizedDescription)")
                    #endif
                }
            }
        }

        // Fallback SwiftData : mode ligne complète, ou Navitia indisponible.
        return try await fetchDeparturesFromSwiftData(
            lineId: lineId,
            fromStopId: fromStopId,
            toStopId: toStopId,
            modelContext: modelContext
        )
    }

    /// Fetch depuis SwiftData (StopTimes) — utilisé comme fallback et pour le mode ligne complète.
    private func fetchDeparturesFromSwiftData(
        lineId: String,
        fromStopId: String?,
        toStopId: String?,
        modelContext: ModelContext
    ) async throws -> [Departure] {

        let tripDescriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.routeId == lineId }
        )
        let trips = try modelContext.fetch(tripDescriptor)
        let tripIds = Set(trips.map { $0.tripId })

        guard !tripIds.isEmpty else { return [] }

        let tripMap = Dictionary(trips.map { ($0.tripId, $0) }, uniquingKeysWith: { first, _ in first })
        var departures: [Departure] = []

        if let fromStopId = fromStopId {
            let stDescriptor = FetchDescriptor<StopTime>(
                predicate: #Predicate { $0.stopId == fromStopId }
            )
            let stopTimes = try modelContext.fetch(stDescriptor)
            let filtered = stopTimes.filter { tripIds.contains($0.tripId) }

            departures = filtered.compactMap { st in
                guard let trip = tripMap[st.tripId] else { return nil }
                return Departure(
                    id: st.tripId,
                    tripId: st.tripId,
                    headsign: trip.headsign,
                    departureTime: st.departureTime,
                    arrivalTime: nil
                )
            }
        } else {
            for chunk in tripIds.chunked(into: 100) {
                let chunkArray = Array(chunk)
                let stDescriptor = FetchDescriptor<StopTime>(
                    predicate: #Predicate { chunkArray.contains($0.tripId) && $0.stopSequence == 1 }
                )
                let stopTimes = try modelContext.fetch(stDescriptor)

                let batchDepartures = stopTimes.compactMap { st -> Departure? in
                    guard let trip = tripMap[st.tripId] else { return nil }
                    return Departure(
                        id: st.tripId,
                        tripId: st.tripId,
                        headsign: trip.headsign,
                        departureTime: st.departureTime,
                        arrivalTime: nil
                    )
                }
                departures.append(contentsOf: batchDepartures)
            }
        }

        return departures.sorted { $0.departureMinutes < $1.departureMinutes }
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
