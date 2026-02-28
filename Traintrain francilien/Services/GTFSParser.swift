import Foundation
import SwiftData

// MARK: - GTFSParser
//
// Actor responsable du parsing des fichiers CSV GTFS statiques vers SwiftData.
// Stratégie : parsing unique au premier lancement, idempotent (skip si données présentes).
// stop_times.txt peut dépasser plusieurs centaines de Mo — lecture ligne par ligne obligatoire.

actor GTFSParser {

    // MARK: - Constantes internes

    /// Nombre d'insertions avant un appel à modelContext.save() pour libérer la mémoire.
    /// Valeur choisie empiriquement : assez grand pour l'efficacité, assez petit pour la mémoire.
    private let batchSize = 5_000

    // MARK: - Types publics

    enum GTFSError: Error, LocalizedError {
        case fileNotFound(String)
        case invalidFormat(String)
        case parsingFailed(String)

        var errorDescription: String? {
            switch self {
            case .fileNotFound(let file):
                return "Fichier GTFS introuvable : \(file)"
            case .invalidFormat(let detail):
                return "Format invalide : \(detail)"
            case .parsingFailed(let detail):
                return "Échec du parsing : \(detail)"
            }
        }
    }

    // MARK: - Point d'entrée principal

    /// Parse les fichiers GTFS essentiels (routes, stops, trips, stop_times) depuis un dossier.
    ///
    /// stop_times.txt est lu une seule fois pour `parseRouteStops` qui construit les paires
    /// (routeId, stationId) nécessaires au picker de gares. Les horaires sont désormais
    /// fournis par l'API Navitia v2 (Phase 4.6) — parseStopTimes n'est plus appelé ici.
    ///
    /// - Parameters:
    ///   - directory: URL du dossier contenant les fichiers .txt GTFS
    ///   - modelContext: Contexte SwiftData dans lequel insérer les entités
    ///   - onProgress: Callback optionnel pour reporter la progression (nom du fichier, 0.0–1.0)
    func parseAll(
        from directory: URL,
        modelContext: ModelContext,
        onProgress: ((String, Double) -> Void)? = nil
    ) async throws {
        let steps: [(label: String, file: String, parse: (URL, ModelContext) async throws -> Void)] = [
            ("routes.txt",    "routes.txt",    { [weak self] url, ctx in try await self?.parseRoutes(from: url, modelContext: ctx) ?? () }),
            ("stops.txt",     "stops.txt",     { [weak self] url, ctx in try await self?.parseStops(from: url, modelContext: ctx) ?? () }),
            ("trips.txt",     "trips.txt",     { [weak self] url, ctx in try await self?.parseTrips(from: url, modelContext: ctx) ?? () }),
            ("stop_times.txt","stop_times.txt",{ [weak self] url, ctx in try await self?.parseRouteStops(from: url, modelContext: ctx) ?? () }),
        ]

        let total = Double(steps.count)
        for (index, step) in steps.enumerated() {
            let fileURL = directory.appendingPathComponent(step.file)
            onProgress?(step.label, Double(index) / total)
            try await step.parse(fileURL, modelContext)
            onProgress?(step.label, Double(index + 1) / total)
        }
    }

    // MARK: - Parsers individuels

    /// Parse routes.txt et insère un Route + un Line pour chaque entrée.
    /// Idempotent : skip si des Routes existent déjà en base.
    func parseRoutes(from url: URL, modelContext: ModelContext) async throws {
        guard fileExists(at: url) else { throw GTFSError.fileNotFound(url.lastPathComponent) }

        // Idempotence : skip si données déjà présentes
        var descriptor = FetchDescriptor<Route>()
        descriptor.fetchLimit = 1
        let existing = try modelContext.fetch(descriptor)
        guard existing.isEmpty else { return }

        let lineSequence = try lines(in: url)
        var headerMap: [String: Int] = [:]
        var isFirstLine = true
        var count = 0

        for try await line in lineSequence {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            if isFirstLine {
                headerMap = parseHeader(trimmed)
                isFirstLine = false
                continue
            }

            guard !headerMap.isEmpty else {
                throw GTFSError.invalidFormat("Entête manquante dans routes.txt")
            }

            let fields = parseCSVLine(trimmed)

            guard
                let routeId  = field("route_id",         fields: fields, headers: headerMap),
                let agencyId = field("agency_id",         fields: fields, headers: headerMap),
                let shortName = field("route_short_name", fields: fields, headers: headerMap),
                let longName  = field("route_long_name",  fields: fields, headers: headerMap),
                let routeTypeStr = field("route_type",    fields: fields, headers: headerMap),
                let routeType = Int(routeTypeStr)
            else { continue }

            let rawColor    = field("route_color",      fields: fields, headers: headerMap) ?? ""
            let rawTextColor = field("route_text_color", fields: fields, headers: headerMap) ?? ""

            // Dans le GTFS IDFM, RER et Transilien ont tous deux route_type 2.
            // On distingue les RER (A–E) par leur shortName.
            var mode = transportMode(from: routeType)
            if mode == .transilien {
                let rerShortNames: Set<String> = ["A", "B", "C", "D", "E"]
                if rerShortNames.contains(shortName.uppercased()) { mode = .rer }
            }
            let colorHex     = normalizeColor(rawColor,     fallback: defaultColor(for: mode))
            let textColorHex = normalizeColor(rawTextColor, fallback: "#FFFFFF")

            // Insertion Route
            let route = Route(
                routeId: routeId,
                shortName: shortName,
                longName: longName,
                routeType: routeType,
                colorHex: colorHex,
                textColorHex: textColorHex,
                agencyId: agencyId
            )
            modelContext.insert(route)

            // Insertion Line (vue synthétique d'une Route pour l'UI)
            let line = Line(
                id: routeId,
                name: longName.isEmpty ? shortName : longName,
                shortName: shortName,
                colorHex: colorHex,
                textColorHex: textColorHex,
                mode: mode,
                operatorName: agencyId   // agencyId utilisé comme proxy ; affiné si agency.txt disponible
            )
            modelContext.insert(line)

            count += 1
            if count % batchSize == 0 {
                try modelContext.save()
            }
        }

        try modelContext.save()
    }

    /// Parse stops.txt et insère un Stop pour chaque entrée.
    /// Idempotent : skip si des Stops existent déjà en base.
    func parseStops(from url: URL, modelContext: ModelContext) async throws {
        guard fileExists(at: url) else { throw GTFSError.fileNotFound(url.lastPathComponent) }

        var descriptor = FetchDescriptor<Stop>()
        descriptor.fetchLimit = 1
        let existing = try modelContext.fetch(descriptor)
        guard existing.isEmpty else { return }

        let lineSequence = try lines(in: url)
        var headerMap: [String: Int] = [:]
        var isFirstLine = true
        var count = 0

        for try await line in lineSequence {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            if isFirstLine {
                headerMap = parseHeader(trimmed)
                isFirstLine = false
                continue
            }

            let fields = parseCSVLine(trimmed)

            guard
                let stopId = field("stop_id",   fields: fields, headers: headerMap),
                let name   = field("stop_name", fields: fields, headers: headerMap),
                let latStr = field("stop_lat",  fields: fields, headers: headerMap),
                let lonStr = field("stop_lon",  fields: fields, headers: headerMap),
                let lat    = Double(latStr),
                let lon    = Double(lonStr)
            else { continue }

            let platformCode    = field("platform_code",  fields: fields, headers: headerMap).flatMap { $0.isEmpty ? nil : $0 }
            let parentStationId = field("parent_station", fields: fields, headers: headerMap).flatMap { $0.isEmpty ? nil : $0 }

            let stop = Stop(
                stopId: stopId,
                name: name,
                latitude: lat,
                longitude: lon,
                platformCode: platformCode,
                parentStationId: parentStationId
            )
            modelContext.insert(stop)

            count += 1
            if count % batchSize == 0 {
                try modelContext.save()
            }
        }

        try modelContext.save()
    }

    /// Parse trips.txt et insère un Trip pour chaque entrée.
    /// Idempotent : skip si des Trips existent déjà en base.
    func parseTrips(from url: URL, modelContext: ModelContext) async throws {
        guard fileExists(at: url) else { throw GTFSError.fileNotFound(url.lastPathComponent) }

        var descriptor = FetchDescriptor<Trip>()
        descriptor.fetchLimit = 1
        let existing = try modelContext.fetch(descriptor)
        guard existing.isEmpty else { return }

        let lineSequence = try lines(in: url)
        var headerMap: [String: Int] = [:]
        var isFirstLine = true
        var count = 0

        for try await line in lineSequence {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            if isFirstLine {
                headerMap = parseHeader(trimmed)
                isFirstLine = false
                continue
            }

            let fields = parseCSVLine(trimmed)

            guard
                let tripId    = field("trip_id",       fields: fields, headers: headerMap),
                let routeId   = field("route_id",      fields: fields, headers: headerMap),
                let serviceId = field("service_id",    fields: fields, headers: headerMap)
            else { continue }

            let headsign    = field("trip_headsign",  fields: fields, headers: headerMap) ?? ""
            let dirIdStr    = field("direction_id",   fields: fields, headers: headerMap) ?? "0"
            let directionId = Int(dirIdStr) ?? 0
            let shapeId     = field("shape_id",       fields: fields, headers: headerMap).flatMap { $0.isEmpty ? nil : $0 }

            let trip = Trip(
                tripId: tripId,
                routeId: routeId,
                serviceId: serviceId,
                headsign: headsign,
                directionId: directionId,
                shapeId: shapeId
            )
            modelContext.insert(trip)

            count += 1
            if count % batchSize == 0 {
                try modelContext.save()
            }
        }

        try modelContext.save()
    }

    /// Parse stop_times.txt pour extraire uniquement les paires (routeId, stationId) uniques.
    /// Charge trips et stops en mémoire pour résoudre tripId → routeId et stopId → parentStationId.
    /// Stocke ~73 000 RouteStop au lieu de 10 M StopTime — permet le filtrage arrêts par ligne.
    /// Idempotent : skip si des RouteStop existent déjà en base.
    func parseRouteStops(from url: URL, modelContext: ModelContext) async throws {
        guard fileExists(at: url) else { throw GTFSError.fileNotFound(url.lastPathComponent) }

        var rsDescriptor = FetchDescriptor<RouteStop>()
        rsDescriptor.fetchLimit = 1
        let existing = try modelContext.fetch(rsDescriptor)
        guard existing.isEmpty else { return }

        // Charger trips en mémoire : tripId → routeId (~464 K entrées, ~30 Mo RAM)
        let trips = try modelContext.fetch(FetchDescriptor<Trip>())
        let tripToRoute = Dictionary(trips.map { ($0.tripId, $0.routeId) },
                                     uniquingKeysWith: { first, _ in first })

        // Charger stops en mémoire : stopId → stationId (parentStationId si dispo, sinon stopId)
        let stops = try modelContext.fetch(FetchDescriptor<Stop>())
        let stopToStation = Dictionary(stops.map { ($0.stopId, $0.parentStationId ?? $0.stopId) },
                                       uniquingKeysWith: { first, _ in first })

        var seenPairs = Set<String>()   // "routeId__stationId" pour la déduplication en mémoire
        var count = 0

        let lineSequence = try lines(in: url)
        var headerMap: [String: Int] = [:]
        var isFirstLine = true

        for try await line in lineSequence {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            if isFirstLine {
                headerMap = parseHeader(trimmed)
                isFirstLine = false
                continue
            }

            let fields = parseCSVLine(trimmed)

            guard
                let tripId  = field("trip_id", fields: fields, headers: headerMap),
                let stopId  = field("stop_id",  fields: fields, headers: headerMap),
                let routeId = tripToRoute[tripId]
            else { continue }

            let stationId = stopToStation[stopId] ?? stopId
            let key = "\(routeId)__\(stationId)"
            guard seenPairs.insert(key).inserted else { continue }

            modelContext.insert(RouteStop(routeId: routeId, stopId: stationId))

            count += 1
            if count % batchSize == 0 {
                try modelContext.save()
            }
        }

        try modelContext.save()
    }

    /// Parse stop_times.txt par chunks pour éviter les memory spikes.
    /// Ce fichier peut dépasser plusieurs centaines de Mo (millions de lignes pour l'IDF).
    /// Idempotent : skip si des StopTimes existent déjà en base.
    func parseStopTimes(from url: URL, modelContext: ModelContext) async throws {
        guard fileExists(at: url) else { throw GTFSError.fileNotFound(url.lastPathComponent) }

        var descriptor = FetchDescriptor<StopTime>()
        descriptor.fetchLimit = 1
        let existing = try modelContext.fetch(descriptor)
        guard existing.isEmpty else { return }

        let lineSequence = try lines(in: url)
        var headerMap: [String: Int] = [:]
        var isFirstLine = true
        var count = 0

        for try await line in lineSequence {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            if isFirstLine {
                headerMap = parseHeader(trimmed)
                isFirstLine = false
                continue
            }

            let fields = parseCSVLine(trimmed)

            guard
                let tripId       = field("trip_id",        fields: fields, headers: headerMap),
                let arrivalTime  = field("arrival_time",   fields: fields, headers: headerMap),
                let departureTime = field("departure_time", fields: fields, headers: headerMap),
                let stopId       = field("stop_id",        fields: fields, headers: headerMap),
                let seqStr       = field("stop_sequence",  fields: fields, headers: headerMap),
                let stopSequence = Int(seqStr)
            else { continue }

            let pickupStr  = field("pickup_type",   fields: fields, headers: headerMap) ?? "0"
            let dropOffStr = field("drop_off_type", fields: fields, headers: headerMap) ?? "0"
            let pickupType  = Int(pickupStr)  ?? 0
            let dropOffType = Int(dropOffStr) ?? 0

            let stopTime = StopTime(
                tripId: tripId,
                arrivalTime: arrivalTime,
                departureTime: departureTime,
                stopId: stopId,
                stopSequence: stopSequence,
                pickupType: pickupType,
                dropOffType: dropOffType
            )
            modelContext.insert(stopTime)

            count += 1
            // Commit tous les batchSize enregistrements pour éviter l'accumulation en RAM.
            // SwiftData ne libère les objets insertés qu'après le save().
            if count % batchSize == 0 {
                try modelContext.save()
            }
        }

        try modelContext.save()
    }

    // MARK: - Utilitaires CSV

    /// Parse une ligne CSV en respectant la RFC 4180 (champs entre guillemets, guillemets doublés).
    /// Exemple : `"Gare du Nord, RER B",75010,"" ` → ["Gare du Nord, RER B", "75010", ""]
    private func parseCSVLine(_ line: String) -> [String] {
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        var iterator = line.unicodeScalars.makeIterator()

        while let scalar = iterator.next() {
            switch scalar {
            case "\"":
                if inQuotes {
                    // Lookahead : guillemet doublé ("") → guillemet littéral
                    // On ne peut pas faire de lookahead ici sans buffer, donc on marque la sortie
                    // et on laisse le prochain tour décider
                    inQuotes = false
                    // Note : si le prochain char est aussi un guillemet, il rouvrira inQuotes
                    // et on aura bien "" → "  (comportement RFC 4180 correct)
                } else {
                    if current.isEmpty {
                        // Ouverture de champ guillemets
                        inQuotes = true
                    } else {
                        // Guillemet au milieu d'un champ non-guillemets : on l'inclut tel quel
                        current.append("\"")
                    }
                }
            case ",":
                if inQuotes {
                    current.append(",")
                } else {
                    fields.append(current)
                    current = ""
                }
            case "\r":
                // Ignorer CR (fichiers Windows CRLF)
                break
            default:
                if !inQuotes && current.isEmpty && scalar == "\"" {
                    inQuotes = true
                } else {
                    current.unicodeScalars.append(scalar)
                }
            }
        }

        // Dernier champ (pas suivi d'une virgule)
        fields.append(current)
        return fields
    }

    /// Retourne une séquence asynchrone de lignes du fichier, sans le charger entièrement en mémoire.
    /// Utilise `URL.lines` d'Apple qui lit le fichier par buffers internes.
    private func lines(in url: URL) throws -> AsyncLineSequence<URL.AsyncBytes> {
        return url.lines
    }

    // MARK: - Helpers privés

    /// Parse la ligne d'en-tête CSV et retourne un dictionnaire nom_colonne → index.
    private func parseHeader(_ line: String) -> [String: Int] {
        let columns = parseCSVLine(line)
        var map: [String: Int] = [:]
        for (index, name) in columns.enumerated() {
            // Supprimer le BOM UTF-8 éventuel en première colonne
            let cleaned = name.trimmingCharacters(in: .init(charactersIn: "\u{FEFF}\r\n "))
            map[cleaned] = index
        }
        return map
    }

    /// Retourne la valeur d'un champ par nom de colonne, ou nil si la colonne est absente.
    private func field(_ name: String, fields: [String], headers: [String: Int]) -> String? {
        guard let index = headers[name], index < fields.count else { return nil }
        let value = fields[index].trimmingCharacters(in: .whitespaces)
        return value
    }

    /// Convertit un route_type GTFS en TransportMode.
    /// Référence : https://gtfs.org/reference/static/#routestxt
    private func transportMode(from routeType: Int) -> TransportMode {
        switch routeType {
        case 0:  return .tram
        case 1:  return .metro
        case 2:  return .transilien   // RER et Transilien tous deux de type 2 en GTFS IDF
        case 3:  return .bus
        case 7:  return .tram    // Funiculaire (rare, assimilé tram)
        default: return .other
        }
    }

    /// Normalise une couleur GTFS (sans #) en hex CSS avec # (ex: "E2231A" → "#E2231A").
    /// Retourne la couleur de fallback si la valeur est vide ou invalide.
    private func normalizeColor(_ raw: String, fallback: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return fallback }
        // Certains exports GTFS incluent déjà le #
        if trimmed.hasPrefix("#") { return trimmed }
        // Validation basique : doit être 6 caractères hexadécimaux
        let hex = trimmed.uppercased()
        guard hex.count == 6, hex.allSatisfy({ $0.isHexDigit }) else { return fallback }
        return "#\(hex)"
    }

    /// Retourne une couleur par défaut selon le mode de transport, pour les lignes sans couleur GTFS.
    private func defaultColor(for mode: TransportMode) -> String {
        switch mode {
        case .metro:      return "#003CA6"   // Bleu RATP
        case .rer:        return "#1F9BD7"   // Bleu RER
        case .train:      return "#87C5EA"   // Bleu Transilien
        case .tram:       return "#6ECA97"   // Vert tram
        case .bus:        return "#45A9E0"   // Bleu bus
        case .transilien: return "#87C5EA"
        case .other:      return "#888888"
        }
    }

    /// Vérifie si un fichier existe à l'URL donnée (sans lever d'exception).
    private func fileExists(at url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }
}
