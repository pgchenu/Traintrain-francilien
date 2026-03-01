import Foundation

enum Constants {
    enum API {
        static let primBaseURL = "https://api-iv.iledefrance-mobilites.fr"
        static let navitiaBaseURL = "https://prim.iledefrance-mobilites.fr/marketplace/v2/navitia"
        static let refreshInterval: TimeInterval = 60 // secondes
        /// Quota Navitia API : 90 000 appels/mois
        static let navitiaMonthlyQuota = 90_000
    }

    enum Cache {
        static let realtimeMaxAgeSeconds: Int = 120
        /// TTL pour les perturbations PRIM (SituationExchange). Données moins volatiles
        /// que les prochains départs, mais suffisamment dynamiques pour un refresh à la minute.
        static let disruptionMaxAgeSeconds: Int = 60
        /// TTL pour le catalogue Navitia : 7 jours (horaires stables).
        static let catalogMaxAgeDays: Int = 7
    }

    enum Catalog {
        /// UserDefaults key pour la date du dernier import du catalogue
        static let lastImportKey = "navitia_catalog_imported_at"
        /// UserDefaults key pour la version du schéma SwiftData
        static let schemaVersionKey = "schema_version"
    }
}
