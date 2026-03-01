import Foundation
import SwiftData
import Observation

/// ViewModel de l'écran d'accueil.
/// Fournit les deux prochains départs par abonnement via Navitia v2 (cache-first).
/// Les horaires sont persistants en cache SwiftData, disponibles hors-ligne.
@Observable
@MainActor
final class HomeViewModel {

    // MARK: - État public

    /// Prochains départs par abonnement : clé = Subscription.id, valeur = (départ1, départ2).
    /// Nil si aucune donnée disponible (pas de clé API, réseau indisponible, aucun prochain train).
    private(set) var nextDepartures: [UUID: (String, String)] = [:]

    // MARK: - Chargement

    /// Charge les deux prochains départs pour chaque abonnement via Navitia.
    /// Appeler à chaque apparition de HomeView ou changement des abonnements.
    func loadNextDepartures(
        for subscriptions: [Subscription],
        modelContext: ModelContext
    ) async {
        var result: [UUID: (String, String)] = [:]

        // Récupérer la clé API depuis Secrets (baked-in à la compilation)
        let apiKey = Secrets.primAPIKey

        await withTaskGroup(of: (UUID, String, String)?.self) { group in
            for subscription in subscriptions {
                group.addTask { [weak self] in
                    guard let self else { return nil }
                    return await self.departurePair(
                        for: subscription,
                        apiKey: apiKey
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
        apiKey: String
    ) async -> (UUID, String, String)? {
        guard let fromStopId = subscription.fromStopId else { return nil }

        // Navitia v2 (cache-first, offline-capable)
        guard !apiKey.isEmpty else { return nil }

        if let pair = await fetchFromNavitia(
            subscription: subscription,
            fromStopId: fromStopId,
            apiKey: apiKey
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
            var byLine = departures.filter { $0.lineId == navLineId }

            // Résolution lazy du sens : si preferredRouteId est nil mais qu'on a une destination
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
                    // Pas de modelContext ici — la sauvegarde sera faite par LineDetailViewModel
                }
            }

            // Filtrer par sens
            if let routeIds = effectiveRouteId, !routeIds.isEmpty {
                let validIds = Set(routeIds.split(separator: ",").map(String.init))
                let byRoute = byLine.filter { dep in dep.routeId.map { validIds.contains($0) } ?? false }
                if !byRoute.isEmpty { byLine = byRoute }
            }

            let filtered = byLine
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
