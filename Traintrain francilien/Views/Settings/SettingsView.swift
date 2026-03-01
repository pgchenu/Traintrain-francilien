import SwiftUI

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var catalog = NavitiaCatalogService.shared
    @State private var apiKey: String = ""
    @State private var hasStoredKey: Bool = false
    @State private var alertMessage: String = ""
    @State private var showAlert: Bool = false

    var body: some View {
        NavigationStack {
            Form {
                Section("API PRIM") {
                    SecureField("Clé API", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button("Enregistrer") { saveKey() }
                        .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty)

                    if hasStoredKey {
                        Button("Supprimer la clé", role: .destructive) { deleteKey() }
                    }
                }

                Section("Catalogue Navitia") {
                    // Affiche la date du dernier import si disponible
                    if let lastDate = catalog.lastImportDate {
                        LabeledContent("Dernière sync", value: lastDate.formatted(date: .abbreviated, time: .shortened))
                    } else {
                        LabeledContent("Dernière sync", value: "Jamais")
                    }

                    // Indicateur de statut courant
                    Label(catalog.isImporting ? "Synchronisation..." : "À jour", systemImage: catalogIcon)
                        .foregroundStyle(catalogColor)

                    // Contrôles selon l'état
                    if catalog.isImporting {
                        ProgressView()
                            .progressViewStyle(.linear)
                    } else {
                        Button("Forcer la mise à jour") {
                            if let apiKey = KeychainService.shared.getPRIMApiKey() {
                                Task {
                                    await catalog.importCatalog(apiKey: apiKey)
                                }
                            } else {
                                alertMessage = "Clé API PRIM requise."
                                showAlert = true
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
            .onAppear { loadStoredKey() }
            .alert("Paramètres", isPresented: $showAlert) {
                Button("OK") {}
            } message: {
                Text(alertMessage)
            }
        }
    }

    // MARK: - Icônes et couleurs de statut Catalogue

    private var catalogIcon: String {
        catalog.isImporting ? "arrow.down.circle" : (catalog.lastImportDate != nil ? "checkmark.circle.fill" : "clock.badge.questionmark")
    }

    private var catalogColor: Color {
        if catalog.isImporting { return .secondary }
        if catalog.lastImportDate != nil { return .green }
        return .secondary
    }

    private func loadStoredKey() {
        Task {
            let key = await KeychainService.shared.getPRIMApiKey()
            hasStoredKey = key != nil
            // Ne pas pré-remplir le champ pour la sécurité
        }
    }

    private func saveKey() {
        Task {
            do {
                try await KeychainService.shared.savePRIMApiKey(apiKey.trimmingCharacters(in: .whitespaces))
                hasStoredKey = true
                apiKey = ""
                alertMessage = "Clé enregistrée avec succès."
            } catch {
                alertMessage = "Erreur : \(error.localizedDescription)"
            }
            showAlert = true
        }
    }

    private func deleteKey() {
        Task {
            do {
                try await KeychainService.shared.deletePRIMApiKey()
                hasStoredKey = false
                alertMessage = "Clé supprimée."
            } catch {
                alertMessage = "Erreur : \(error.localizedDescription)"
            }
            showAlert = true
        }
    }
}

#Preview {
    SettingsView()
}
