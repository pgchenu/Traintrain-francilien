import Foundation
import SwiftData

// MARK: - DisruptionService

/// Orchestre la récupération PRIM et la persistance SwiftData des perturbations.
///
/// Responsabilités :
///   - Appel `PRIMService.fetchDisruptions` (actor isolé)
///   - Suppression + réinsertion en SwiftData (stratégie replace-all par lineId)
///   - Tracking de fraîcheur via `CacheManager`
///   - Calcul du statut agrégé d'une ligne (sévérité max des perturbations actives)
///
/// TTL : 60 secondes (cf. `Constants.Cache.disruptionMaxAgeSeconds`)
/// Stratégie de cache : replace-all à chaque refresh, pas de merge par ID.
///   Justification : le volume de perturbations par ligne est faible (<20),
///   et la suppression préalable évite les doublons sans coût notable.
@MainActor
@Observable
final class DisruptionService {

    static let shared = DisruptionService()
    private init() {}

    // MARK: - État observable

    /// Vrai pendant un fetch en cours (utilisé pour afficher un indicateur de chargement).
    var isFetching = false

    /// Description de la dernière erreur PRIM, nil si aucune erreur.
    /// N'est valorisé que pour les erreurs qui méritent feedback utilisateur
    /// (unauthorized, rateLimited, réseau). Les réponses vides sont ignorées.
    var lastError: String? = nil

    // MARK: - Refresh

    /// Rafraîchit les perturbations d'une ligne depuis PRIM et les persiste en SwiftData.
    ///
    /// La méthode est ré-entrante-safe : un deuxième appel concurrent est ignoré
    /// si un fetch est déjà en cours pour cette instance.
    ///
    /// - Parameters:
    ///   - lineId:       Identifiant de la ligne (ex: "IDFM:C01742")
    ///   - apiKey:       Clé API PRIM (doit être lue depuis Keychain)
    ///   - modelContext: Contexte SwiftData du thread principal
    func refresh(lineId: String, apiKey: String, modelContext: ModelContext) async {
        guard !isFetching else { return }
        isFetching = true
        lastError = nil
        defer { isFetching = false }

        do {
            // Fetch PRIM (actor isolé → appel cross-actor)
            let dtos = try await PRIMService.shared.fetchDisruptions(lineId: lineId, apiKey: apiKey)

            // Supprimer toutes les perturbations existantes pour cette ligne
            // avant réinsertion (stratégie replace-all).
            try modelContext.delete(
                model: Disruption.self,
                where: #Predicate<Disruption> { disruption in
                    disruption.lineId == lineId
                }
            )

            // Insérer les nouvelles perturbations
            for dto in dtos {
                let disruption = Disruption(
                    disruptionId: dto.disruptionId,
                    lineId:       dto.lineId,
                    title:        dto.title,
                    summary:      dto.summary,
                    cause:        dto.cause,
                    effect:       dto.effect,
                    severity:     dto.severity,
                    startDate:    dto.startDate,
                    endDate:      dto.endDate
                )
                modelContext.insert(disruption)
            }

            try modelContext.save()

            // Marquer le cache comme frais pour cette ligne
            CacheManager.shared.setLastFetch(for: "disruptions-\(lineId)")

        } catch let primError as PRIMError {
            // Erreurs réseau / auth : signaler à l'UI
            lastError = primError.localizedDescription
        } catch {
            // Erreur SwiftData inattendue : logguer sans crasher
            lastError = "Erreur de persistance : \(error.localizedDescription)"
        }
    }

    // MARK: - Fraîcheur du cache

    /// Retourne `true` si les perturbations de cette ligne ont été fetchées
    /// il y a moins de `Constants.Cache.disruptionMaxAgeSeconds` secondes.
    func isFresh(lineId: String) -> Bool {
        CacheManager.shared.isFresh(
            for: "disruptions-\(lineId)",
            maxAge: TimeInterval(Constants.Cache.disruptionMaxAgeSeconds)
        )
    }

    // MARK: - Statut agrégé

    /// Calcule la sévérité maximale parmi les perturbations actives et à venir d'une ligne.
    ///
    /// Algorithme : `.interrupted` > `.disrupted` > `.normal`
    ///
    /// - Parameters:
    ///   - lineId:      Ligne à évaluer.
    ///   - disruptions: Toutes les perturbations en base (le filtrage par lineId est fait ici).
    /// - Returns: Sévérité la plus haute trouvée, ou `.normal` si aucune perturbation active.
    func lineStatus(for lineId: String, disruptions: [Disruption]) -> DisruptionSeverity {
        let relevant = disruptions.filter {
            $0.lineId == lineId && ($0.isOngoing || $0.isUpcoming)
        }

        if relevant.contains(where: { $0.severity == .interrupted }) { return .interrupted }
        if relevant.contains(where: { $0.severity == .disrupted })   { return .disrupted }
        return .normal
    }
}
