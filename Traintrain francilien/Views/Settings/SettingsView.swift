import SwiftUI

struct SettingsView: View {
    @State private var catalog = NavitiaCatalogService.shared
    @State private var alertMessage: String = ""
    @State private var showAlert: Bool = false

    var body: some View {
        NavigationStack {
            Form {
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
        }
    }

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
