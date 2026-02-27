import Foundation
import SwiftData

// MARK: - DisruptionsViewModel

/// ViewModel pour `DisruptionsView` — perturbations d'une ligne abonnée.
///
/// Responsabilités :
///   - Filtrer et trier les perturbations en cours / à venir depuis le cache SwiftData
///   - Déclencher un refresh PRIM via `DisruptionService`
///   - Exposer l'état de chargement, erreur et fraîcheur du cache
///
/// Usage :
/// ```swift
/// @State private var viewModel = DisruptionsViewModel(subscription: sub)
/// // Dans .task { viewModel.loadFromCache(allDisruptions: ...) }
/// ```
@Observable
@MainActor
final class DisruptionsViewModel {

    // MARK: - État observable

    /// Perturbations actives (startDate <= now && endDate > now ou nil).
    var ongoingDisruptions: [Disruption] = []

    /// Perturbations à venir (startDate > now).
    var upcomingDisruptions: [Disruption] = []

    /// Sévérité agrégée de la ligne (max des perturbations actives/à venir).
    var lineStatus: DisruptionSeverity = .normal

    /// Vrai pendant un refresh réseau.
    var isLoading = false

    /// Message d'erreur à afficher (nil = pas d'erreur).
    var errorMessage: String? = nil

    /// Date du dernier refresh réussi depuis CacheManager.
    var lastRefreshDate: Date? = nil

    // MARK: - Privé

    private let subscription: Subscription

    // MARK: - Init

    init(subscription: Subscription) {
        self.subscription = subscription
    }

    // MARK: - Chargement depuis le cache local

    /// Filtre les perturbations SwiftData pour la ligne de l'abonnement,
    /// les trie chronologiquement et met à jour le statut agrégé.
    ///
    /// Appelée :
    ///   - Au lancement de la vue (.task)
    ///   - Après un refresh réseau
    ///   - Sur changement de `allDisruptions` (.onChange)
    func loadFromCache(allDisruptions: [Disruption]) {
        let lineDisruptions = allDisruptions.filter { $0.lineId == subscription.lineId }

        ongoingDisruptions = lineDisruptions
            .filter { $0.isOngoing }
            .sorted { $0.startDate < $1.startDate }

        upcomingDisruptions = lineDisruptions
            .filter { $0.isUpcoming }
            .sorted { $0.startDate < $1.startDate }

        lineStatus = DisruptionService.shared.lineStatus(
            for: subscription.lineId,
            disruptions: allDisruptions
        )

        lastRefreshDate = CacheManager.shared.lastFetch(for: "disruptions-\(subscription.lineId)")
    }

    // MARK: - Refresh réseau

    /// Rafraîchit les perturbations depuis PRIM si la clé API est disponible.
    ///
    /// Flow :
    ///   1. Lire la clé API depuis Keychain
    ///   2. Appeler DisruptionService.refresh (qui fetch + persiste)
    ///   3. Propager l'éventuelle erreur dans `errorMessage`
    func refresh(modelContext: ModelContext) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        let apiKey = await KeychainService.shared.getPRIMApiKey() ?? ""
        guard !apiKey.isEmpty else {
            errorMessage = "Cle API PRIM non configuree. Rendez-vous dans Reglages."
            return
        }

        await DisruptionService.shared.refresh(
            lineId: subscription.lineId,
            apiKey: apiKey,
            modelContext: modelContext
        )

        errorMessage = DisruptionService.shared.lastError
    }
}
