import Foundation

enum Constants {
    enum API {
        nonisolated static let primBaseURL = "https://api-iv.iledefrance-mobilites.fr"
        nonisolated static let navitiaBaseURL = "https://prim.iledefrance-mobilites.fr/marketplace/v2/navitia"
        nonisolated static let refreshInterval: TimeInterval = 60 // secondes
        /// Quota Navitia API : 90 000 appels/mois
        nonisolated static let navitiaMonthlyQuota = 90_000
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

    enum Notifications {
        /// Identifiant BGAppRefreshTask — doit correspondre à Info.plist BGTaskSchedulerPermittedIdentifiers
        static let bgTaskIdentifier = "com.traintrain.francilien.disruption-refresh"

        // MARK: UserDefaults keys
        /// Bool — notifications activées par l'utilisateur (indépendant du statut iOS)
        static let enabledKey = "notifications_enabled"
        /// Bool — permission iOS déjà demandée (pour ne demander qu'une fois)
        static let permissionAskedKey = "notifications_permission_asked"
        /// Int — seuil de retard en minutes avant notification
        static let delayThresholdKey = "notifications_delay_threshold_minutes"
        /// [String] — IDs de perturbations déjà notifiées (évite les doublons)
        static let notifiedDisruptionIdsKey = "notified_disruption_ids"
        /// Préfixe de clé pour le cooldown par ligne : "notif_delay_cooldown_{lineId}"
        static let delayCooldownKeyPrefix = "notif_delay_cooldown_"
        /// Préfixe de clé pour l'opt-in par ligne : "notif_line_{lineId}"
        /// Valeur par défaut : true (toutes les lignes notifiées quand le global est actif)
        static let lineEnabledKeyPrefix = "notif_line_"

        // MARK: Valeurs par défaut
        static let defaultDelayThreshold = 5
        /// Cooldown entre deux notifications de retard sur la même ligne : 15 min
        static let delayCooldownSeconds: TimeInterval = 15 * 60
    }
}
