import SwiftUI

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var gtfs = GTFSDownloadService.shared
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

                Section("Données horaires") {
                    // Affiche la date du dernier import si disponible
                    if let lastDate = gtfs.lastImportDate {
                        LabeledContent("Dernier import", value: lastDate.formatted(date: .abbreviated, time: .shortened))
                    }

                    // Indicateur de statut courant
                    Label(gtfs.status.label, systemImage: statusIcon)
                        .foregroundStyle(statusColor)

                    // Contrôles selon l'état actif ou non
                    if gtfs.status.isActive {
                        ProgressView()
                            .progressViewStyle(.linear)
                        Button("Annuler", role: .destructive) {
                            gtfs.cancel()
                        }
                    } else {
                        Button(gtfs.lastImportDate == nil ? "Charger les données horaires" : "Mettre à jour les données") {
                            gtfs.startImport(modelContext: modelContext)
                        }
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

    // MARK: - Icônes et couleurs de statut GTFS

    private var statusIcon: String {
        switch gtfs.status {
        case .idle:    return "clock.badge.questionmark"
        case .done:    return "checkmark.circle.fill"
        case .failed:  return "exclamationmark.triangle.fill"
        default:       return "arrow.down.circle"
        }
    }

    private var statusColor: Color {
        switch gtfs.status {
        case .done:    return .green
        case .failed:  return .red
        default:       return .secondary
        }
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
