//
//  Traintrain_francilienApp.swift
//  Traintrain francilien
//

import SwiftUI
import SwiftData
import UIKit
import UserNotifications

// MARK: - NotificationNavigationState

/// Transmet l'identifiant d'un abonnement depuis un tap sur notification vers HomeView.
/// Partagé via l'environnement SwiftUI.
@Observable
@MainActor
final class NotificationNavigationState {
    var pendingSubscriptionId: UUID? = nil
}

// MARK: - UNUserNotificationCenterDelegate

/// Reçoit les callbacks iOS pour les taps sur notification.
/// Classe séparée car App est une struct SwiftUI.
@MainActor
private final class AppNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {

    let navigationState: NotificationNavigationState

    init(navigationState: NotificationNavigationState) {
        self.navigationState = navigationState
    }

    /// Afficher les notifications en foreground (bannières + son + badge).
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .badge])
    }

    /// Tap sur une notification → naviguer vers la ligne concernée (deep link).
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        if let idString = userInfo["subscriptionId"] as? String,
           let id = UUID(uuidString: idString) {
            Task { @MainActor in
                self.navigationState.pendingSubscriptionId = id
            }
        }
        completionHandler()
    }
}

// MARK: - AppDelegate (BGTask registration)

/// AppDelegate minimal pour enregistrer les BGTasks avant la fin du lancement.
/// Apple exige cet enregistrement avant que l'app ne soit "launched".
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        BackgroundRefreshService.shared.register()
        return true
    }
}

// MARK: - App

@main
struct Traintrain_francilienApp: App {

    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false

    @State private var notificationState = NotificationNavigationState()
    @State private var notificationDelegate: AppNotificationDelegate?

    var sharedModelContainer: ModelContainer = {
        // V2 : schéma actuel (sans Route, Trip, StopTime + avec DepartureCache)
        let schema = Schema([
            Line.self,
            Stop.self,
            Subscription.self,
            RouteStop.self,
            Disruption.self,
            DepartureCache.self,
        ])

        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

        do {
            return try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(notificationState)
                .fullScreenCover(isPresented: Binding(
                    get: { !hasCompletedOnboarding },
                    set: { if !$0 { hasCompletedOnboarding = true } }
                )) {
                    OnboardingView()
                }
                .task {
                    // Configurer les services avec le ModelContainer
                    BackgroundRefreshService.shared.configure(with: sharedModelContainer)
                    NavitiaCatalogService.shared.configure(with: sharedModelContainer)

                    // Configurer le delegate UNUserNotificationCenter
                    let delegate = AppNotificationDelegate(navigationState: notificationState)
                    UNUserNotificationCenter.current().delegate = delegate
                    notificationDelegate = delegate  // conserver la référence forte

                    // Demander la permission de notifications (première fois uniquement)
                    await NotificationService.shared.requestPermission()

                    // Remettre le badge à 0 au lancement
                    await NotificationService.shared.resetBadge()

                    // Import catalogue Navitia si nécessaire
                    await NavitiaCatalogService.shared.importCatalogIfNeeded()
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .background:
                        // Planifier une tâche BGAppRefresh pour la prochaine vérification
                        BackgroundRefreshService.shared.scheduleNextRefresh()
                    case .active:
                        // Resynchroniser le statut de permission + remettre le badge à 0
                        Task {
                            await NotificationService.shared.refreshAuthorizationStatus()
                            await NotificationService.shared.resetBadge()
                        }
                    default:
                        break
                    }
                }
        }
        .modelContainer(sharedModelContainer)
    }
}
