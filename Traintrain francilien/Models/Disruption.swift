import Foundation
import SwiftData

// MARK: - Sévérité

/// Représente l'état de service d'une ligne à un instant donné.
/// Utilisé à la fois par le modèle SwiftData et par les ViewModels.
///
/// Ordre de sévérité croissant : normal < disrupted < interrupted
public enum DisruptionSeverity: String, Codable, Sendable {
    case normal      // Vert  — service normal
    case disrupted   // Orange — perturbé (retards, suppressions partielles)
    case interrupted // Rouge  — interrompu (pas de service)
}

// MARK: - Modèle SwiftData

/// Perturbation persistée localement pour le mode offline.
///
/// Lifecycle du cache :
///   - Insertée par `DisruptionService.refresh(lineId:apiKey:modelContext:)`
///   - Supprimée et réinsérée à chaque refresh (pas de merge par ID)
///   - TTL géré par `CacheManager` via la clé "disruptions-{lineId}"
///   - `cachedAt` conservé pour debug et audit ; ne pilote pas l'invalidation
@Model
final class Disruption {

    // MARK: Champs persistés

    /// Identifiant PRIM de la situation (ex: "IDFM:disruption:xxx").
    /// Non utilisé comme @Attribute(.unique) car SwiftData ne supporte pas
    /// la contrainte unique sur des modèles non-PrimaryKey en iOS 17.
    var disruptionId: String

    /// Identifiant de la ligne concernée (clé de filtrage principale).
    var lineId: String

    /// Titre court, affiché dans les listes et les bannières.
    var title: String

    /// Description longue de la perturbation.
    var summary: String

    /// Cause opérationnelle (ex: "TRAVAUX", "INCIDENT", "GREVE").
    var cause: String?

    /// Effet sur le service (ex: "Retards", "Suppressions partielles").
    var effect: String?

    /// Sévérité calculée à partir de Severity + Condition SIRI.
    var severity: DisruptionSeverity

    /// Début de la période de validité.
    var startDate: Date

    /// Fin de la période de validité (nil = durée indéterminée).
    var endDate: Date?

    /// Horodatage d'insertion en cache local.
    var cachedAt: Date

    // MARK: Computed

    /// Vrai si la perturbation est active à l'instant présent.
    var isOngoing: Bool {
        let now = Date()
        return startDate <= now && (endDate == nil || endDate! > now)
    }

    /// Vrai si la perturbation débutera dans le futur.
    var isUpcoming: Bool {
        startDate > Date()
    }

    // MARK: Init

    init(
        disruptionId: String,
        lineId: String,
        title: String,
        summary: String,
        cause: String?,
        effect: String?,
        severity: DisruptionSeverity,
        startDate: Date,
        endDate: Date?,
        cachedAt: Date = Date()
    ) {
        self.disruptionId = disruptionId
        self.lineId       = lineId
        self.title        = title
        self.summary      = summary
        self.cause        = cause
        self.effect       = effect
        self.severity     = severity
        self.startDate    = startDate
        self.endDate      = endDate
        self.cachedAt     = cachedAt
    }
}
