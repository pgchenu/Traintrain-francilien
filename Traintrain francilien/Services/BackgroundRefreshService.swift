import BackgroundTasks
import SwiftData

// MARK: - BackgroundRefreshService

/// Orchestre la vérification des perturbations en arrière-plan via BGAppRefreshTask.
///
/// Configuration requise (une seule fois à l'init de l'app) :
///   1. `register()` — avant le premier affichage de WindowGroup
///   2. `configure(with:)` — après création du ModelContainer
///   3. `scheduleNextRefresh()` — quand l'app passe en arrière-plan (scenePhase == .background)
///
/// Info.plist (action manuelle Xcode) :
///   Ajouter la clé `BGTaskSchedulerPermittedIdentifiers` (Array) avec la valeur :
///   `com.traintrain.francilien.disruption-refresh`
///
/// iOS décide de la fréquence réelle (~15 min minimum selon les habitudes d'utilisation).
final class BackgroundRefreshService {

    static let shared = BackgroundRefreshService()
    private init() {}

    // ModelContainer passé depuis App (Sendable, thread-safe)
    private var modelContainer: ModelContainer?

    // MARK: - Configuration

    func configure(with modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
    }

    // MARK: - Enregistrement BGTask

    /// À appeler dans App.init() ou AppDelegate.didFinishLaunchingWithOptions.
    /// Apple exige que l'enregistrement se fasse avant la fin du lancement.
    func register() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Constants.Notifications.bgTaskIdentifier,
            using: nil
        ) { [weak self] task in
            guard let appRefreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self?.handleRefresh(task: appRefreshTask)
        }
    }

    /// Soumet une nouvelle requête BGAppRefreshTask au système.
    /// À appeler à chaque fois que l'app passe en arrière-plan.
    func scheduleNextRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Constants.Notifications.bgTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60) // 15 min minimum
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            #if DEBUG
            print("[BackgroundRefreshService] submit() échoué : \(error)")
            #endif
        }
    }

    // MARK: - Exécution de la tâche

    private func handleRefresh(task: BGAppRefreshTask) {
        // Replanifier immédiatement pour la prochaine fois
        scheduleNextRefresh()

        guard let modelContainer else {
            task.setTaskCompleted(success: false)
            return
        }

        let apiKey = Secrets.primAPIKey
        guard !apiKey.isEmpty else {
            task.setTaskCompleted(success: false)
            return
        }

        // Tout le travail se fait sur le MainActor (SwiftData + services @MainActor)
        let refreshTask = Task { @MainActor in
            let context = modelContainer.mainContext
            let subscriptions = (try? context.fetch(FetchDescriptor<Subscription>())) ?? []

            // Synchroniser le statut de permission avant d'envoyer des notifs
            await NotificationService.shared.refreshAuthorizationStatus()

            for subscription in subscriptions {
                // 1. Refresh perturbations depuis PRIM
                await DisruptionService.shared.refresh(
                    lineId: subscription.lineId,
                    apiKey: apiKey,
                    modelContext: context
                )

                // 2. Lire les perturbations fraîches depuis SwiftData
                let lineId = subscription.lineId
                let disruptions = (try? context.fetch(
                    FetchDescriptor<Disruption>(
                        predicate: #Predicate { $0.lineId == lineId }
                    )
                )) ?? []

                // 3. Notifier si nouvelles perturbations
                await NotificationService.shared.checkAndNotify(
                    disruptions: disruptions,
                    subscription: subscription
                )
            }
        }

        // iOS peut tuer la tâche avant la fin — annuler proprement
        task.expirationHandler = { refreshTask.cancel() }

        Task {
            _ = await refreshTask.result
            task.setTaskCompleted(success: !refreshTask.isCancelled)
        }
    }
}
