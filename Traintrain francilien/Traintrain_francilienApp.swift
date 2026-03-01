//
//  Traintrain_francilienApp.swift
//  Traintrain francilien
//

import SwiftUI
import SwiftData

@main
struct Traintrain_francilienApp: App {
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
                .task {
                    // Configurer les services avec le ModelContainer
                    if let apiKey = await KeychainService.shared.getPRIMApiKey() {
                        await NavitiaCatalogService.shared.importCatalogIfNeeded(apiKey: apiKey)
                    }
                }
        }
        .modelContainer(sharedModelContainer)
    }
}
