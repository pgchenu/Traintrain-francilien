import Foundation
import SwiftData

/// Cache persistant pour les horaires des départs.
/// Permet une charge hors-ligne des horaires avec un TTL adaptatif selon la proximité de la date.
@Model final class DepartureCache {
    /// Clé unique du cache : "stop_area:IDFM:43047_20260301"
    @Attribute(.unique) var cacheKey: String

    /// Identifiant de l'arrêt Navitia au format IDFM
    var stopAreaId: String

    /// Date au format YYYYMMDD (ex: "20260301")
    var dateKey: String

    /// Les départs sérialisés en JSON (Array de NavitiaDeparture)
    var departuresData: Data

    /// Timestamp du dernier fetch réseau
    var fetchedAt: Date

    /// Timestamp d'expiration (basé sur TTL adaptatif)
    var expiresAt: Date

    init(cacheKey: String, stopAreaId: String, dateKey: String, departuresData: Data, fetchedAt: Date, expiresAt: Date) {
        self.cacheKey = cacheKey
        self.stopAreaId = stopAreaId
        self.dateKey = dateKey
        self.departuresData = departuresData
        self.fetchedAt = fetchedAt
        self.expiresAt = expiresAt
    }

    /// Le cache est expiré si la date actuelle dépasse expiresAt.
    var isExpired: Bool {
        Date() > expiresAt
    }

    /// Calcule le TTL adaptatif selon la proximité de la date du cache.
    /// - J-2 à J+0 (horaires figés) : 7 jours
    /// - J+1 à J+3 (horaires évolutifs) : 4 heures
    /// - J+4+ (prévisionnels lointains) : 24 heures
    static func adaptiveTTL(for dateKey: String) -> TimeInterval {
        let calendar = Calendar.current
        let now = calendar.startOfDay(for: Date())

        // Parser dateKey au format YYYYMMDD
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd"
        guard let cacheDate = formatter.date(from: dateKey) else {
            return 86_400 // Fallback 24h
        }

        let days = calendar.dateComponents([.day], from: now, to: cacheDate).day ?? 0

        switch days {
        case -2...0:
            // Horaires figés : 7 jours
            return 7 * 86_400
        case 1...3:
            // Horaires évolutifs : 4 heures
            return 4 * 3_600
        default:
            // Prévisionnels lointains : 24 heures
            return 86_400
        }
    }
}
