import SwiftUI
import UserNotifications

struct SettingsView: View {
    @State private var catalog = NavitiaCatalogService.shared
    @State private var alertMessage: String = ""
    @State private var showAlert: Bool = false

    // Notifications — persistance UserDefaults via @AppStorage
    @AppStorage(Constants.Notifications.enabledKey) private var notificationsEnabled = false
    @AppStorage(Constants.Notifications.delayThresholdKey) private var delayThreshold = Constants.Notifications.defaultDelayThreshold

    var body: some View {
        NavigationStack {
            Form {
                // MARK: - Catalogue Navitia
                Section("Catalogue Navitia") {
                    if let lastDate = catalog.lastImportDate {
                        LabeledContent("Dernière sync", value: lastDate.formatted(date: .abbreviated, time: .shortened))
                    } else {
                        LabeledContent("Dernière sync", value: "Jamais")
                    }

                    Label(catalog.isImporting ? "Synchronisation..." : "À jour", systemImage: catalogIcon)
                        .foregroundStyle(catalogColor)

                    if catalog.isImporting {
                        ProgressView()
                            .progressViewStyle(.linear)
                    } else {
                        Button("Forcer la mise à jour") {
                            Task {
                                let apiKey = Secrets.primAPIKey
                                if apiKey.isEmpty {
                                    alertMessage = "Clé API PRIM non configurée. Relancer generate_secrets.py."
                                    showAlert = true
                                } else {
                                    await catalog.importCatalog(apiKey: apiKey)
                                }
                            }
                        }
                    }

                    if let error = catalog.importError {
                        Text("Erreur : \(error)")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                // MARK: - Notifications
                Section("Notifications") {
                    notificationStatusRow

                    if NotificationService.shared.authorizationStatus == .authorized ||
                       NotificationService.shared.authorizationStatus == .provisional {

                        Toggle("Activer les notifications", isOn: $notificationsEnabled)

                        if notificationsEnabled {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Seuil de retard : **\(delayThreshold) min**")
                                    .font(.subheadline)
                                Slider(
                                    value: Binding(
                                        get: { Double(delayThreshold) },
                                        set: { delayThreshold = Int($0) }
                                    ),
                                    in: 2...15,
                                    step: 1
                                )
                                Text("Une notification est envoyée quand le prochain train a au moins \(delayThreshold) min de retard.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }

                    } else if NotificationService.shared.authorizationStatus == .denied {
                        Text("Les notifications sont refusées dans les Réglages iOS.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        Button("Ouvrir les Réglages iOS") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    } else {
                        // .notDetermined — la permission n'a pas encore été demandée
                        Button("Autoriser les notifications") {
                            Task {
                                await NotificationService.shared.requestPermission()
                            }
                        }
                    }
                }

                // MARK: - À propos
                Section("À propos") {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                    Link("Portail PRIM", destination: URL(string: "https://prim.iledefrance-mobilites.fr")!)
                }
            }
            .navigationTitle("Paramètres")
            .alert("Paramètres", isPresented: $showAlert) {
                Button("OK") {}
            } message: {
                Text(alertMessage)
            }
            .task {
                // Synchroniser le statut d'autorisation iOS au premier affichage
                await NotificationService.shared.refreshAuthorizationStatus()
            }
        }
    }

    // MARK: - Sous-vues

    @ViewBuilder
    private var notificationStatusRow: some View {
        let status = NotificationService.shared.authorizationStatus
        switch status {
        case .authorized, .provisional:
            Label("Autorisées", systemImage: "bell.badge.fill")
                .foregroundStyle(.green)
        case .denied:
            Label("Refusées", systemImage: "bell.slash.fill")
                .foregroundStyle(.red)
        case .notDetermined:
            Label("Non demandées", systemImage: "bell.fill")
                .foregroundStyle(.secondary)
        case .ephemeral:
            Label("Temporaires", systemImage: "bell.fill")
                .foregroundStyle(.orange)
        @unknown default:
            Label("Statut inconnu", systemImage: "bell.fill")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Catalogue helpers

    private var catalogIcon: String {
        catalog.isImporting ? "arrow.down.circle" : (catalog.lastImportDate != nil ? "checkmark.circle.fill" : "clock.badge.questionmark")
    }

    private var catalogColor: Color {
        if catalog.isImporting { return .secondary }
        if catalog.lastImportDate != nil { return .green }
        return .secondary
    }
}

#Preview {
    SettingsView()
}
