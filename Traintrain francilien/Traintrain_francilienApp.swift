//
//  Traintrain_francilienApp.swift
//  Traintrain francilien
//

import SwiftUI
import SwiftData

@main
struct Traintrain_francilienApp: App {
    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            Line.self,
            Stop.self,
            Route.self,
            Trip.self,
            StopTime.self,
            Subscription.self,
            RouteStop.self,
            Disruption.self,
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
        }
        .modelContainer(sharedModelContainer)
    }
}
