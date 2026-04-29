import Foundation
import SwiftData
import Observation

/// Service pour importer et maintenir le catalogue des lignes et arrêts depuis Navitia.
/// Peuple les modèles SwiftData (Line, Stop, RouteStop) via l'API Navitia.
@MainActor
@Observable
final class NavitiaCatalogService {
    static let shared = NavitiaCatalogService()

    private var modelContainer: ModelContainer?
    private var modelContext: ModelContext?

    var isImporting = false
    var lastImportDate: Date? {
        UserDefaults.standard.object(forKey: "navitia_catalog_imported_at") as? Date
    }
    var importError: String? = nil

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 120
        return URLSession(configuration: cfg)
    }()

    nonisolated private let navitiaBaseURL = Constants.Backend.baseURL + Constants.Backend.navitiaPath

    /// Configure le service avec un ModelContainer pour accéder à SwiftData.
    func configure(with container: ModelContainer) {
        self.modelContainer = container
        self.modelContext = ModelContext(container)
    }

    /// Importe le catalogue s'il n'a pas été importé depuis 7 jours.
    func importCatalogIfNeeded() async {
        let lastImport = UserDefaults.standard.object(forKey: "navitia_catalog_imported_at") as? Date
        let shouldImport = lastImport == nil || Date().timeIntervalSince(lastImport!) > 7 * 86_400

        if shouldImport {
            await importCatalog()
        }
    }

    /// Importe ou met à jour le catalogue complet.
    func importCatalog() async {
        isImporting = true
        importError = nil

        do {
            guard let context = modelContext else {
                throw NSError(domain: "NavitiaCatalogService", code: -1, userInfo: [NSLocalizedDescriptionKey: "ModelContext non configuré"])
            }

            // Récupérer les lignes
            let lines = try await fetchLines()

            // Importer les lignes et leurs arrêts
            for line in lines {
                try await importLineWithStops(line: line, context: context)
            }

            // Marquer l'importation comme réussie
            UserDefaults.standard.set(Date(), forKey: "navitia_catalog_imported_at")
            try context.save()

            isImporting = false
        } catch {
            importError = error.localizedDescription
            isImporting = false
        }
    }

    // MARK: - Requêtes API

    private func fetchLines() async throws -> [[String: Any]] {
        var allLines: [[String: Any]] = []
        var start = 0
        let pageSize = 100

        while true {
            let url = try buildURL(
                path: "/lines",
                queryItems: [
                    URLQueryItem(name: "count", value: "\(pageSize)"),
                    URLQueryItem(name: "start_page", value: "\(start)"),
                    URLQueryItem(name: "filter", value: "line.is_active=true"),
                ]
            )

            var request = URLRequest(url: url)
            try await applyAuth(&request)

            let data = try await performRequest(request)
            let response = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let lines = (response?["lines"] as? [[String: Any]]) ?? []

            allLines.append(contentsOf: lines)

            if lines.count < pageSize {
                break
            }
            start += pageSize
        }

        return allLines
    }

    private func fetchStopsForLine(lineId: String) async throws -> [[String: Any]] {
        var allStops: [[String: Any]] = []
        var start = 0
        let pageSize = 100

        while true {
            let encodedId = lineId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? lineId
            let url = try buildURL(
                path: "/lines/\(encodedId)/stop_areas",
                queryItems: [
                    URLQueryItem(name: "count", value: "\(pageSize)"),
                    URLQueryItem(name: "start_page", value: "\(start)"),
                ]
            )

            var request = URLRequest(url: url)
            try await applyAuth(&request)

            let data = try await performRequest(request)
            let response = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let stops = (response?["stop_areas"] as? [[String: Any]]) ?? []

            allStops.append(contentsOf: stops)

            if stops.count < pageSize {
                break
            }
            start += pageSize
        }

        return allStops
    }

    // MARK: - Import SwiftData

    private func importLineWithStops(line: [String: Any], context: ModelContext) async throws {
        guard let lineId = line["id"] as? String else { return }
        guard let lineName = line["name"] as? String else { return }
        let shortName = (line["code"] as? String) ?? ""
        let operatorName = ((line["network"] as? [String: Any])?["name"] as? String) ?? "Unknown"

        // Mapper commercial_mode -> TransportMode
        let transportMode = mapCommercialMode(line: line)

        // Upsert la ligne
        let fetchDescriptor = FetchDescriptor<Line>(
            predicate: #Predicate { $0.id == lineId }
        )
        let existingLine = try context.fetch(fetchDescriptor).first

        if let existing = existingLine {
            existing.name = lineName
            existing.shortName = shortName
            existing.mode = transportMode
            existing.colorHex = extractColor(from: line)
            existing.operatorName = operatorName
        } else {
            let newLine = Line(
                id: lineId,
                name: lineName,
                shortName: shortName,
                colorHex: extractColor(from: line),
                textColorHex: "#FFFFFF",
                mode: transportMode,
                operatorName: operatorName
            )
            context.insert(newLine)
        }

        // Récupérer et importer les arrêts
        let stops = try await fetchStopsForLine(lineId: lineId)
        for stop in stops {
            try importStop(stop: stop, lineId: lineId, context: context)
        }
    }

    private func importStop(stop: [String: Any], lineId: String, context: ModelContext) throws {
        guard let stopId = stop["id"] as? String else { return }
        guard let stopName = stop["name"] as? String else { return }
        let coord = stop["coord"] as? [String: Any]
        let latitude = coord?["lat"] as? Double ?? 0.0
        let longitude = coord?["lon"] as? Double ?? 0.0

        // Upsert l'arrêt
        let fetchDescriptor = FetchDescriptor<Stop>(
            predicate: #Predicate { $0.stopId == stopId }
        )
        let existingStop = try context.fetch(fetchDescriptor).first

        if existingStop == nil {
            let newStop = Stop(
                stopId: stopId,
                name: stopName,
                latitude: latitude,
                longitude: longitude
            )
            context.insert(newStop)
        }

        // Créer ou mettre à jour la relation RouteStop
        let rsDescriptor = FetchDescriptor<RouteStop>(
            predicate: #Predicate { $0.routeId == lineId && $0.stopId == stopId }
        )
        let existingRS = try context.fetch(rsDescriptor).first

        if existingRS == nil {
            let routeStop = RouteStop(
                routeId: lineId,
                stopId: stopId
            )
            context.insert(routeStop)
        }
    }

    // MARK: - Auth

    private func applyAuth(_ request: inout URLRequest) async throws {
        let token = try await AppAttestService.shared.validToken()
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    }

    // MARK: - Helpers

    private func mapCommercialMode(line: [String: Any]) -> TransportMode {
        let mode = (line["commercial_modes"] as? [[String: Any]])?.first?["name"] as? String
        switch mode {
        case "Metro": return .metro
        case "RER": return .rer
        case "Train": return .transilien
        case "Tramway": return .tram
        case "Bus": return .bus
        default: return .bus
        }
    }

    private func extractColor(from line: [String: Any]) -> String {
        return (line["color"] as? String) ?? "#000000"
    }

    private func buildURL(path: String, queryItems: [URLQueryItem]) throws -> URL {
        var components = URLComponents(string: navitiaBaseURL + path)
        components?.queryItems = queryItems
        guard let url = components?.url else {
            throw URLError(.badURL)
        }
        return url
    }

    private func performRequest(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            throw URLError(.init(rawValue: httpResponse.statusCode))
        }

        return data
    }
}
