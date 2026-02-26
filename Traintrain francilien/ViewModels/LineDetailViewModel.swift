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
    }

    // MARK: - État public

    private(set) var departures: [Departure] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String? = nil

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

    // MARK: - Logique de fetch (privée)

    private func fetchDepartures(
        lineId: String,
        fromStopId: String?,
        toStopId: String?,
        modelContext: ModelContext
    ) async throws -> [Departure] {

        // 1. Récupérer tous les Trips associés à la ligne (routeId == lineId en GTFS IDFM).
        let tripDescriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.routeId == lineId }
        )
        let trips = try modelContext.fetch(tripDescriptor)
        let tripIds = Set(trips.map { $0.tripId })

        guard !tripIds.isEmpty else { return [] }

        // Index des trips pour un lookup O(1) lors de la construction des Departure.
        let tripMap = Dictionary(trips.map { ($0.tripId, $0) }, uniquingKeysWith: { first, _ in first })

        var departures: [Departure] = []

        if let fromStopId = fromStopId {
            // Mode "segment gare-à-gare" : on cherche les StopTimes au stop de départ.
            // La gare d'arrivée est laissée pour Phase 2 (enrichissement avec l'heure d'arrivée).
            let stDescriptor = FetchDescriptor<StopTime>(
                predicate: #Predicate { $0.stopId == fromStopId }
            )
            let stopTimes = try modelContext.fetch(stDescriptor)

            // Filtrer pour ne conserver que les StopTimes appartenant à cette ligne.
            let filtered = stopTimes.filter { tripIds.contains($0.tripId) }

            departures = filtered.compactMap { st in
                guard let trip = tripMap[st.tripId] else { return nil }
                return Departure(
                    id: st.tripId,
                    tripId: st.tripId,
                    headsign: trip.headsign,
                    departureTime: st.departureTime,
                    arrivalTime: nil    // TODO Phase 2 : enrichir avec l'heure au stop destination
                )
            }
        } else {
            // Mode "ligne complète" : on prend le premier StopTime de chaque trip (stop_sequence == 1).
            // Fetch par batch de 100 tripIds pour éviter une clause IN trop large et les pics mémoire.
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

        // Tri croissant par heure de départ (en minutes depuis minuit).
        return departures.sorted { $0.departureMinutes < $1.departureMinutes }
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
