import Foundation
import SwiftData
import ZIPFoundation

// MARK: - GTFSDownloadService
//
// Service responsable du téléchargement, décompression et import du feed GTFS IDFM.
// Singleton @MainActor @Observable — ses propriétés sont lisibles directement depuis SwiftUI.
//
// Flux :
//   1. downloadZip()   — télécharge le .zip dans le dossier temporaire (~300 Mo)
//   2. extractZip()    — décompresse dans un dossier temporaire unique (UUID)
//   3. GTFSParser      — parse les fichiers .txt et insère dans SwiftData par batches
//   4. Cleanup         — supprime les fichiers temporaires (defer)
//
// TTL : l'import est manuel (bouton dans les Paramètres). La date du dernier import
// est persistée en UserDefaults ("gtfsLastImport"). Aucun import automatique.

@Observable
@MainActor
final class GTFSDownloadService {

    // MARK: - Singleton

    static let shared = GTFSDownloadService()
    private init() {}

    // MARK: - État

    enum ImportStatus: Equatable {
        case idle
        case downloading        // téléchargement en cours (indéterminé)
        case extracting         // décompression
        case parsing(String)    // parsing du fichier en cours (nom du fichier)
        case done               // terminé avec succès
        case failed(String)     // erreur avec message

        var isActive: Bool {
            switch self {
            case .idle, .done, .failed: return false
            default: return true
            }
        }

        var label: String {
            switch self {
            case .idle:               return "Non chargé"
            case .downloading:        return "Téléchargement…"
            case .extracting:         return "Décompression…"
            case .parsing(let file):  return "Parsing \(file)…"
            case .done:               return "À jour"
            case .failed(let msg):    return "Erreur : \(msg)"
            }
        }
    }

    private(set) var status: ImportStatus = .idle
    private var importTask: Task<Void, Never>?

    // MARK: - Persistance

    /// Date du dernier import réussi, persistée en UserDefaults.
    /// Nil si aucun import n'a jamais été effectué.
    var lastImportDate: Date? {
        UserDefaults.standard.object(forKey: "gtfsLastImport") as? Date
    }

    // MARK: - API publique

    /// Lance l'import complet en arrière-plan. Sans effet si un import est déjà en cours.
    func startImport(modelContext: ModelContext) {
        guard !status.isActive else { return }
        importTask = Task { await performImport(modelContext: modelContext) }
    }

    /// Annule l'import en cours et remet le statut à .idle.
    func cancel() {
        importTask?.cancel()
        importTask = nil
        status = .idle
    }

    // MARK: - Import (privé)

    private func performImport(modelContext: ModelContext) async {
        do {
            // 1. Téléchargement du .zip (~300 Mo, indéterminé côté UI)
            status = .downloading
            let zipURL = try await downloadZip()

            // 2. Décompression dans un répertoire temporaire unique
            status = .extracting
            let extractDir = try extractZip(at: zipURL)

            // Nettoyage garanti même en cas d'erreur de parsing
            defer {
                try? FileManager.default.removeItem(at: zipURL)
                try? FileManager.default.removeItem(at: extractDir)
            }

            // 3. Parsing via GTFSParser (actor) — mise à jour du statut à chaque fichier
            let parser = GTFSParser()
            try await parser.parseAll(from: extractDir, modelContext: modelContext) { [weak self] file, _ in
                // Le callback est appelé depuis l'actor GTFSParser, on réenvoie sur MainActor
                Task { @MainActor [weak self] in
                    self?.status = .parsing(file)
                }
            }

            // 4. Succès — persistance de la date et mise à jour du statut
            UserDefaults.standard.set(Date(), forKey: "gtfsLastImport")
            status = .done

        } catch is CancellationError {
            // Annulation explicite via cancel() : on remet idle sans afficher d'erreur
            status = .idle
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    // MARK: - Téléchargement

    /// Télécharge le feed GTFS IDFM et le sauvegarde dans le dossier temporaire système.
    /// Note : URLSession.data(from:) lèvera une CancellationError si la Task est annulée.
    private func downloadZip() async throws -> URL {
        guard let url = URL(string: Constants.GTFS.downloadURL) else {
            throw URLError(.badURL)
        }
        let (data, _) = try await URLSession.shared.data(from: url)
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("IDFM-gtfs.zip")
        try data.write(to: dest)
        return dest
    }

    // MARK: - Décompression

    /// Décompresse le .zip dans un répertoire temporaire nommé par UUID.
    /// ZIPFoundation expose FileManager.unzipItem(at:to:) via une extension.
    private func extractZip(at zipURL: URL) throws -> URL {
        let extractDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
        try FileManager.default.unzipItem(at: zipURL, to: extractDir)
        return extractDir
    }
}
