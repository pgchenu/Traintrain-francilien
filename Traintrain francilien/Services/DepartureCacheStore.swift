import Foundation
import SwiftData

/// Acteur qui gère la persistance des caches d'horaires dans SwiftData.
/// Isolé dans un @ModelActor pour gérer l'accès thread-safe au ModelContext.
@ModelActor
actor DepartureCacheStore {
    /// Récupère les départs cachés pour une clé donnée.
    /// Retourne nil si le cache n'existe pas ou est expiré.
    func fetch(key: String) throws -> [NavitiaDeparture]? {
        var fetchDescriptor = FetchDescriptor<DepartureCache>(
            predicate: #Predicate { $0.cacheKey == key }
        )
        fetchDescriptor.fetchLimit = 1

        guard let cached = try modelContext.fetch(fetchDescriptor).first else {
            return nil
        }

        // Si expiré, retourner nil (mais garder la donnée pour fallback offline)
        if cached.isExpired {
            return nil
        }

        // Décoder les départs depuis Data
        let decoder = JSONDecoder()
        let departures = try decoder.decode([NavitiaDeparture].self, from: cached.departuresData)
        return departures
    }

    /// Enregistre les départs en cache avec un TTL adaptatif basé sur la date.
    func store(key: String, departures: [NavitiaDeparture], date: Date) throws {
        // Extraire dateKey et stopAreaId depuis la clé (format: "stop_area:IDFM:43047_20260301")
        let parts = key.split(separator: "_", maxSplits: 1, omittingEmptySubsequences: false)
        let stopAreaId = String(parts.first ?? "")
        let dateKey = parts.count > 1 ? String(parts[1]) : ""

        // Supprimer le cache existant s'il y a
        let fetchDescriptor = FetchDescriptor<DepartureCache>(
            predicate: #Predicate { $0.cacheKey == key }
        )
        if let existing = try modelContext.fetch(fetchDescriptor).first {
            modelContext.delete(existing)
        }

        // Encoder les départs
        let encoder = JSONEncoder()
        let departuresData = try encoder.encode(departures)

        // Calculer TTL adaptatif
        let ttl = DepartureCache.adaptiveTTL(for: dateKey)
        let expiresAt = date.addingTimeInterval(ttl)

        // Insérer le nouveau cache
        let newCache = DepartureCache(
            cacheKey: key,
            stopAreaId: stopAreaId,
            dateKey: dateKey,
            departuresData: departuresData,
            fetchedAt: date,
            expiresAt: expiresAt
        )
        modelContext.insert(newCache)
        try modelContext.save()
    }

    /// Supprime tous les caches expirés.
    func deleteExpired() throws {
        let fetchDescriptor = FetchDescriptor<DepartureCache>(
            predicate: #Predicate { $0.isExpired }
        )
        let expired = try modelContext.fetch(fetchDescriptor)
        for item in expired {
            modelContext.delete(item)
        }
        if !expired.isEmpty {
            try modelContext.save()
        }
    }

    /// Récupère les départs du cache même s'ils sont expirés (fallback offline).
    func fetchExpiredIfAvailable(key: String) throws -> [NavitiaDeparture]? {
        var fetchDescriptor = FetchDescriptor<DepartureCache>(
            predicate: #Predicate { $0.cacheKey == key }
        )
        fetchDescriptor.fetchLimit = 1

        guard let cached = try modelContext.fetch(fetchDescriptor).first else {
            return nil
        }

        let decoder = JSONDecoder()
        let departures = try decoder.decode([NavitiaDeparture].self, from: cached.departuresData)
        return departures
    }
}
