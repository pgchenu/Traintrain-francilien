import Foundation

final class CacheManager {
    static let shared = CacheManager()
    private init() {}

    // Enregistre le timestamp du dernier fetch temps réel pour un stopId
    func setLastFetch(for stopId: String) {
        UserDefaults.standard.set(Date(), forKey: "lastFetch_\(stopId)")
    }

    // Retourne le timestamp du dernier fetch (nil si jamais fetchée)
    func lastFetch(for stopId: String) -> Date? {
        UserDefaults.standard.object(forKey: "lastFetch_\(stopId)") as? Date
    }

    // Indique si le cache est frais (< maxAge secondes)
    func isFresh(for stopId: String, maxAge: TimeInterval = 30) -> Bool {
        guard let last = lastFetch(for: stopId) else { return false }
        return Date().timeIntervalSince(last) < maxAge
    }
}
