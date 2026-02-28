import Foundation
import SwiftData
import Observation

/// ViewModel de l'écran d'accueil.
/// Fournit les deux prochains départs par abonnement via Navitia v2 (cache-first).
/// Fallback sur les StopTimes SwiftData si Navitia est indisponible.
@Observable
@MainActor
final class HomeViewModel {

    // MARK: - État public

    /// Prochains départs par abonnement : clé = Subscription.id, valeur = (départ1, départ2).
    /// Nil si aucune donnée disponible (pas de clé API, réseau indisponible, aucun prochain train).
    private(set) var nextDepartures: [UUID: (String, String)] = [:]

    // MARK: - Chargement

    /// Charge les deux prochains départs pour chaque abonnement.
    /// Tente Navitia v2 en premier, puis fallback SwiftData.
    /// Appeler à chaque apparition de HomeView ou changement des abonnements.
    func loadNextDepartures(
        for subscriptions: [Subscription],
        modelContext: ModelContext
    ) async {
        var result: [UUID: (String, String)] = [:]

        // Récupérer la clé API une fois pour tous les abonnements
        let apiKey = await KeychainService.shared.getPRIMApiKey() ?? ""

        await withTaskGroup(of: (UUID, String, String)?.self) { group in
            for subscription in subscriptions {
                group.addTask { [weak self] in
                    guard let self else { return nil }
                    return await self.departurePair(
                        for: subscription,
                        apiKey: apiKey,
                        modelContext: modelContext
                    )
                }
            }

            for await pair in group {
                if let (id, dep1, dep2) = pair {
                    result[id] = (dep1, dep2)
                }
            }
        }

        nextDepartures = result
    }

    // MARK: - Fetch par abonnement (privé)

    private func departurePair(
        for subscription: Subscription,
        apiKey: String,
        modelContext: ModelContext
    ) async -> (UUID, String, String)? {
        guard let fromStopId = subscription.fromStopId else { return nil }

        // Tentative Navitia v2
        if !apiKey.isEmpty {
            if let pair = await fetchFromNavitia(
                subscription: subscription,
                fromStopId: fromStopId,
                apiKey: apiKey
            ) {
                return (subscription.id, pair.0, pair.1)
            }
        }

        // Fallback SwiftData (StopTimes)
        if let pair = try? fetchFromSwiftData(
            subscription: subscription,
            fromStopId: fromStopId,
            modelContext: modelContext
        ) {
            return (subscription.id, pair.0, pair.1)
        }

        return nil
    }

    private func fetchFromNavitia(
        subscription: Subscription,
        fromStopId: String,
        apiKey: String
    ) async -> (String, String)? {
        do {
            let departures = try await NavitiaService.shared.fetchDepartures(
                gtfsStopId: fromStopId,
                apiKey: apiKey,
                count: 50
            )
            let navLineId = NavitiaService.shared.navitiaLineId(from: subscription.lineId)
            let filtered = departures
                .filter { $0.lineId == navLineId }
                .filter { $0.departureDate >= Date() }
                .prefix(2)

            let formatted = filtered.map { formatTime($0.departureDate) }
            if formatted.count >= 2 { return (formatted[0], formatted[1]) }
            if formatted.count == 1 { return (formatted[0], "--:--") }
        } catch {
            // Silencieux — on passe au fallback
        }
        return nil
    }

    private func fetchFromSwiftData(
        subscription: Subscription,
        fromStopId: String,
        modelContext: ModelContext
    ) throws -> (String, String)? {
        let lineId = subscription.lineId
        let nowMinutes = currentMinutes()

        let tripDescriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.routeId == lineId }
        )
        let trips = try modelContext.fetch(tripDescriptor)
        guard !trips.isEmpty else { return nil }
        let tripIds = Set(trips.map { $0.tripId })

        let stDescriptor = FetchDescriptor<StopTime>(
            predicate: #Predicate { $0.stopId == fromStopId },
            sortBy: [SortDescriptor(\.departureTime)]
        )
        let stopTimes = try modelContext.fetch(stDescriptor)

        let upcoming = stopTimes
            .filter { tripIds.contains($0.tripId) }
            .filter { departureMinutes(from: $0.departureTime) >= nowMinutes }
            .prefix(2)

        let formatted = upcoming.map { formatGTFSTime($0.departureTime) }
        if formatted.count >= 2 { return (formatted[0], formatted[1]) }
        if formatted.count == 1 { return (formatted[0], "--:--") }
        return nil
    }

    // MARK: - Helpers privés

    private func currentMinutes() -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    private func departureMinutes(from gtfsTime: String) -> Int {
        let parts = gtfsTime.split(separator: ":").map { Int($0) ?? 0 }
        guard parts.count >= 2 else { return 0 }
        return parts[0] * 60 + parts[1]
    }

    /// Formate une Date en "HH:MM".
    private func formatTime(_ date: Date) -> String {
        let cal = Calendar.current
        let h = cal.component(.hour,   from: date)
        let m = cal.component(.minute, from: date)
        return String(format: "%02d:%02d", h, m)
    }

    /// Formate un temps GTFS "HH:MM:SS" en "HH:MM" (modulo 24 pour trains de nuit).
    private func formatGTFSTime(_ gtfsTime: String) -> String {
        let parts = gtfsTime.split(separator: ":").map { Int($0) ?? 0 }
        guard parts.count >= 2 else { return "--:--" }
        let hours = parts[0] % 24
        let minutes = parts[1]
        return String(format: "%02d:%02d", hours, minutes)
    }
}
