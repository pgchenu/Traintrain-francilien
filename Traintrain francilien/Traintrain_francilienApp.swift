//
//  Traintrain_francilienApp.swift
//  Traintrain francilien
//

import SwiftUI
import SwiftData

@main
struct Traintrain_francilienApp: App {
    var sharedModelContainer: ModelContainer = {
        // V1 : schéma initial (avec Route, Trip, StopTime)
        let v1Schema = Schema([
            Line.self,
            Stop.self,
            Route.self,
            Trip.self,
            StopTime.self,
            Subscription.self,
            RouteStop.self,
            Disruption.self,
        ])

        // V2 : schéma actuel (sans Route, Trip, StopTime + avec DepartureCache)
        let v2Schema = Schema([
            Line.self,
            Stop.self,
            Subscription.self,
            RouteStop.self,
            Disruption.self,
            DepartureCache.self,
        ])

        let v1Config = ModelConfiguration(schema: v1Schema, isStoredInMemoryOnly: false)
        let v2Config = ModelConfiguration(schema: v2Schema, isStoredInMemoryOnly: false)

        let migrationPlan = SchemaMigrationPlan(
            schemas: [v1Schema, v2Schema],
            stages: [
                .lightweight(
                    fromVersion: v1Schema,
                    toVersion: v2Schema
                ),
            ]
        )

        do {
            return try ModelContainer(
                for: v2Schema,
                migrationPlan: migrationPlan,
                configurations: [v2Config]
            )
        } catch {
            // Fallback : try to reset schema if migration fails
            let schemaVersion = UserDefaults.standard.integer(forKey: Constants.Catalog.schemaVersionKey)
            if schemaVersion < 2 {
                UserDefaults.standard.set(2, forKey: Constants.Catalog.schemaVersionKey)
                #if DEBUG
                print("[SwiftData] Migration fallback: schema reset to v2")
                #endif
            }
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .task {
                    // Configurer les services avec le ModelContainer
                    NavitiaCatalogService.shared.configure(with: sharedModelContainer)
                }
        }
        .modelContainer(sharedModelContainer)
    }
}
