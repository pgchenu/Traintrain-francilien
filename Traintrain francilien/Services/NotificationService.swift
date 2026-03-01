import Foundation
import UserNotifications

// MARK: - NotificationService

/// Gère les notifications locales : perturbations (en cours / à venir) et retards.
///
/// Responsabilités :
///   - Demander et suivre le statut de permission iOS (`authorizationStatus`)
///   - Envoyer une notification immédiate pour une perturbation en cours
///   - Programmer une notification via `UNCalendarNotificationTrigger` pour une perturbation à venir
///   - Envoyer une notification de retard (avec cooldown de 15 min par ligne)
///   - Tracker les IDs de perturbations déjà notifiées (UserDefaults) pour éviter les doublons
///
/// Thread-safety : @MainActor (cohérent avec DisruptionService, ViewModels)
/// Observation  : @Observable pour que SettingsView réagisse à `authorizationStatus`
@MainActor
@Observable
final class NotificationService {

    static let shared = NotificationService()
    private init() {}

    private let center = UNUserNotificationCenter.current()

    // MARK: - État observable

    /// Statut d'autorisation iOS actuel. Mis à jour au lancement et quand l'app repasse active.
    private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined

    // MARK: - Permission

    /// Demande la permission iOS (une seule fois — no-op si déjà déterminé).
    /// Active les notifications par défaut si l'utilisateur accepte.
    func requestPermission() async {
        let current = await center.notificationSettings()
        guard current.authorizationStatus == .notDetermined else {
            authorizationStatus = current.authorizationStatus
            return
        }
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .badge, .sound])
            authorizationStatus = granted ? .authorized : .denied
            if granted {
                // Activer les notifs dès que la permission est accordée
                UserDefaults.standard.set(true, forKey: Constants.Notifications.enabledKey)
            }
            UserDefaults.standard.set(true, forKey: Constants.Notifications.permissionAskedKey)
        } catch {
            authorizationStatus = .denied
        }
    }

    /// Synchronise `authorizationStatus` avec l'état réel iOS.
    /// À appeler quand l'app repasse au premier plan.
    func refreshAuthorizationStatus() async {
        authorizationStatus = await center.notificationSettings().authorizationStatus
    }

    // MARK: - Settings (lus depuis UserDefaults à chaque appel)

    /// `true` si l'utilisateur a activé les notifications dans l'app (global).
    var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: Constants.Notifications.enabledKey)
    }

    /// Seuil de retard en minutes pour déclencher une notification de retard.
    var delayThresholdMinutes: Int {
        let v = UserDefaults.standard.integer(forKey: Constants.Notifications.delayThresholdKey)
        return v == 0 ? Constants.Notifications.defaultDelayThreshold : v
    }

    // MARK: - Préférences par ligne

    /// Retourne `true` si les notifications sont activées pour cette ligne spécifique.
    /// Par défaut `true` pour toutes les lignes (opt-out individuel possible).
    func isLineEnabled(_ lineId: String) -> Bool {
        let key = Constants.Notifications.lineEnabledKeyPrefix + lineId
        // Si la clé n'existe pas encore → true par défaut
        guard UserDefaults.standard.object(forKey: key) != nil else { return true }
        return UserDefaults.standard.bool(forKey: key)
    }

    /// Active ou désactive les notifications pour une ligne spécifique.
    func setLineEnabled(_ lineId: String, _ enabled: Bool) {
        let key = Constants.Notifications.lineEnabledKeyPrefix + lineId
        UserDefaults.standard.set(enabled, forKey: key)
    }

    // MARK: - Perturbations

    /// Vérifie les nouvelles perturbations et envoie / programme des notifications.
    ///
    /// - Perturbation déjà notifiée (ID connu) → ignorée silencieusement
    /// - `isOngoing == true`  → notification immédiate ("Perturbation en cours")
    /// - `isUpcoming == true` → notification programmée à `startDate` ("Perturbation prévue")
    ///
    /// Les IDs notifiés sont persistés dans UserDefaults (max 500 entrées).
    func checkAndNotify(disruptions: [Disruption], subscription: Subscription) async {
        guard isEnabled,
              authorizationStatus == .authorized || authorizationStatus == .provisional,
              isLineEnabled(subscription.lineId)
        else { return }

        let lineName = subscription.line?.name ?? "ligne"
        var notifiedIds = loadNotifiedIds()
        var hasNew = false

        for disruption in disruptions {
            guard !notifiedIds.contains(disruption.disruptionId) else { continue }

            if disruption.isOngoing {
                await send(
                    id: "disruption-ongoing-\(disruption.disruptionId)",
                    title: "⚠️ Perturbation en cours — \(lineName)",
                    body: disruption.title,
                    subscription: subscription,
                    trigger: nil
                )
                notifiedIds.insert(disruption.disruptionId)
                hasNew = true

            } else if disruption.isUpcoming {
                // Programmer la notification pour le début de la perturbation
                let comps = Calendar.current.dateComponents(
                    [.year, .month, .day, .hour, .minute],
                    from: disruption.startDate
                )
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)

                await send(
                    id: "disruption-upcoming-\(disruption.disruptionId)",
                    title: "📅 Perturbation prévue — \(lineName)",
                    body: disruption.title,
                    subscription: subscription,
                    trigger: trigger
                )
                notifiedIds.insert(disruption.disruptionId)
                hasNew = true
            }
        }

        if hasNew {
            saveNotifiedIds(notifiedIds)
        }
    }

    // MARK: - Retards

    /// Envoie une notification si le retard dépasse le seuil et que le cooldown est terminé.
    ///
    /// Cooldown : 1 notification de retard max toutes les 15 min par ligne.
    func checkAndNotifyDelay(minutesLate: Int, subscription: Subscription) async {
        guard isEnabled,
              authorizationStatus == .authorized || authorizationStatus == .provisional,
              minutesLate >= delayThresholdMinutes
        else { return }

        let cooldownKey = Constants.Notifications.delayCooldownKeyPrefix + subscription.lineId
        if let last = UserDefaults.standard.object(forKey: cooldownKey) as? Date,
           Date().timeIntervalSince(last) < Constants.Notifications.delayCooldownSeconds {
            return
        }

        let lineName = subscription.line?.name ?? "ligne"
        await send(
            id: "delay-\(subscription.id.uuidString)-\(Int(Date().timeIntervalSince1970))",
            title: "🕐 Retard sur \(lineName)",
            body: "Le prochain train a \(minutesLate) min de retard.",
            subscription: subscription,
            trigger: nil
        )
        UserDefaults.standard.set(Date(), forKey: cooldownKey)
    }

    // MARK: - Badge

    /// Remet le badge à 0. À appeler quand l'app repasse au premier plan.
    func resetBadge() async {
        try? await center.setBadgeCount(0)
    }

    // MARK: - Helpers privés

    private func send(
        id: String,
        title: String,
        body: String,
        subscription: Subscription,
        trigger: UNNotificationTrigger?
    ) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = [
            "subscriptionId": subscription.id.uuidString,
            "lineId": subscription.lineId
        ]
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        try? await center.add(request)
    }

    private func loadNotifiedIds() -> Set<String> {
        let array = UserDefaults.standard.stringArray(
            forKey: Constants.Notifications.notifiedDisruptionIdsKey
        ) ?? []
        return Set(array)
    }

    private func saveNotifiedIds(_ ids: Set<String>) {
        // Limiter à 500 IDs pour éviter une croissance infinie
        let trimmed = Array(ids.prefix(500))
        UserDefaults.standard.set(trimmed, forKey: Constants.Notifications.notifiedDisruptionIdsKey)
    }
}
