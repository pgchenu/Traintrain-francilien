import Foundation
import SwiftData
import Observation

@Observable
final class TrainTrackingViewModel {

    // MARK: - Types

    /// Snapshot immuable des infos temps reel, decouple de LineDetailViewModel.
    struct RealTimeInfoSnapshot {
        let delayMinutes: Int?
        let status: String  // rawValue de DepartureStatus ("onTime", "delayed", etc.)
    }

    /// Statut global du train derive des stops ou du snapshot initial.
    enum GlobalTrainStatus {
        case onTime
        case delayed(Int)  // minutes
        case cancelled
        case unknown
    }

    /// Un arret du train sur le trajet, avec ses horaires theoriques et son etat.
    struct TrainStop: Identifiable {
        let id: String              // stopId
        let stopId: String
        let name: String
        let sequence: Int           // stopSequence GTFS
        let theoreticalArrival: String?     // "HH:MM" format affichage
        let theoreticalDeparture: String    // "HH:MM" format affichage
        let theoreticalDepartureMinutes: Int  // minutes depuis minuit (brute, peut > 1440)
        var delayMinutes: Int?
        var status: String?  // "onTime" | "delayed" | "cancelled" | "early" | "unknown"
    }

    // MARK: - Proprietes

    let subscription: Subscription
    let tripId: String
    let headsign: String
    let initialRealTimeInfo: RealTimeInfoSnapshot?

    private(set) var stops: [TrainStop] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String? = nil

    /// Position du train sur la ligne : 0.0 = avant premiere gare, 1.0 = apres derniere gare
    private(set) var trainPosition: CGFloat = 0.0

    /// Index de l'arret de depart du segment courant
    private(set) var currentSegmentIndex: Int = 0

    /// Date du dernier rafraichissement reussi
    private(set) var lastRefreshedAt: Date? = nil

    /// Indique si un rafraichissement est en cours
    private(set) var isRefreshing = false

    private var storedApiKey: String? = nil
    private var trackingTask: Task<Void, Never>? = nil

    // MARK: - Computed

    /// Statut global du train derive des arrets charges ou du snapshot initial.
    var globalStatus: GlobalTrainStatus {
        if !stops.isEmpty {
            if stops.contains(where: { $0.status == "cancelled" }) { return .cancelled }
            let maxDelay = stops.compactMap { $0.delayMinutes }.filter { $0 > 0 }.max() ?? 0
            if maxDelay > 0 { return .delayed(maxDelay) }
            if stops.contains(where: { $0.status != nil }) { return .onTime }
        }
        if let info = initialRealTimeInfo {
            if info.status == "cancelled" { return .cancelled }
            if info.status == "delayed", let d = info.delayMinutes, d > 0 { return .delayed(d) }
            if info.status == "onTime" { return .onTime }
        }
        return .unknown
    }

    // MARK: - Init

    init(
        subscription: Subscription,
        tripId: String,
        headsign: String,
        initialRealTimeInfo: RealTimeInfoSnapshot? = nil
    ) {
        self.subscription = subscription
        self.tripId = tripId
        self.headsign = headsign
        self.initialRealTimeInfo = initialRealTimeInfo
    }

    // MARK: - Chargement des arrets

    @MainActor
    func loadStops(modelContext: ModelContext) async {
        isLoading = true
        errorMessage = nil

        guard let apiKey = await KeychainService.shared.getPRIMApiKey(), !apiKey.isEmpty else {
            errorMessage = "Cle API manquante. Configure-la dans Parametres."
            isLoading = false
            return
        }

        storedApiKey = apiKey

        guard !tripId.isEmpty else {
            errorMessage = "Identifiant du train non disponible pour ce depart."
            isLoading = false
            return
        }

        do {
            let navStops = try await NavitiaService.shared.fetchVehicleJourneyStops(
                vehicleJourneyId: tripId,
                apiKey: apiKey
            )

            guard !navStops.isEmpty else {
                errorMessage = "Aucun arret trouve pour ce train."
                isLoading = false
                return
            }

            stops = navStops.map { st in
                let depMinutes = Self.parseNavitiaDatetimeToMinutes(st.departureDatetime)
                let arrMinutes = st.arrivalDatetime.map { Self.parseNavitiaDatetimeToMinutes($0) }

                return TrainStop(
                    id: st.stopId,
                    stopId: st.stopId,
                    name: st.stopName,
                    sequence: st.stopSequence,
                    theoreticalArrival: arrMinutes.map { Self.formatMinutesToDisplay($0) },
                    theoreticalDeparture: Self.formatMinutesToDisplay(depMinutes),
                    theoreticalDepartureMinutes: depMinutes,
                    delayMinutes: initialRealTimeInfo?.delayMinutes,
                    status: initialRealTimeInfo?.status
                )
            }

            computePosition()
            lastRefreshedAt = Date()
        } catch {
            errorMessage = "Erreur de chargement : \(error.localizedDescription)"
        }

        isLoading = false
    }

    // MARK: - Tracking

    func startTracking() {
        trackingTask?.cancel()
        trackingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, let self else { break }
                await self.doRefresh()
            }
        }
        // Premier tick immediat apres chargement
        computePosition()
        lastRefreshedAt = Date()
    }

    func stopTracking() {
        trackingTask?.cancel()
        trackingTask = nil
    }

    // MARK: - Refresh

    /// Rafraichissement public (pull-to-refresh).
    @MainActor
    func refresh() async {
        await doRefresh()
    }

    /// Rafraichissement periodique interne.
    @MainActor
    private func doRefresh() async {
        guard let apiKey = storedApiKey, !stops.isEmpty else {
            computePosition()
            lastRefreshedAt = Date()
            return
        }

        isRefreshing = true
        defer { isRefreshing = false }

        do {
            let navStops = try await NavitiaService.shared.fetchVehicleJourneyStops(
                vehicleJourneyId: tripId,
                apiKey: apiKey
            )
            if !navStops.isEmpty {
                stops = navStops.map { st in
                    let depMinutes = Self.parseNavitiaDatetimeToMinutes(st.departureDatetime)
                    let arrMinutes = st.arrivalDatetime.map { Self.parseNavitiaDatetimeToMinutes($0) }
                    return TrainStop(
                        id: st.stopId,
                        stopId: st.stopId,
                        name: st.stopName,
                        sequence: st.stopSequence,
                        theoreticalArrival: arrMinutes.map { Self.formatMinutesToDisplay($0) },
                        theoreticalDeparture: Self.formatMinutesToDisplay(depMinutes),
                        theoreticalDepartureMinutes: depMinutes,
                        delayMinutes: initialRealTimeInfo?.delayMinutes,
                        status: initialRealTimeInfo?.status
                    )
                }
            }
        } catch {
            // Echec silencieux : on garde les stops existants
        }

        computePosition()
        lastRefreshedAt = Date()
    }

    // MARK: - Calcul de position

    private func computePosition() {
        guard stops.count >= 2 else {
            trainPosition = 0.0
            currentSegmentIndex = 0
            return
        }

        let currentMinutes = Self.currentTimeInMinutes()

        // Chercher le dernier stop dont l'heure effective de depart est <= maintenant
        var lastPassedIndex: Int? = nil
        for (index, stop) in stops.enumerated() {
            let effectiveDeparture = stop.theoreticalDepartureMinutes + (stop.delayMinutes ?? 0)
            if effectiveDeparture <= currentMinutes {
                lastPassedIndex = index
            }
        }

        guard let passedIndex = lastPassedIndex else {
            // Le train n'a pas encore atteint la premiere gare
            trainPosition = 0.0
            currentSegmentIndex = 0
            return
        }

        if passedIndex >= stops.count - 1 {
            // Le train a depasse la derniere gare
            trainPosition = 1.0
            currentSegmentIndex = stops.count - 1
            return
        }

        // Interpolation lineaire entre le stop passe et le suivant
        let stopI = stops[passedIndex]
        let stopNext = stops[passedIndex + 1]

        let departI = stopI.theoreticalDepartureMinutes + (stopI.delayMinutes ?? 0)
        let departNext = stopNext.theoreticalDepartureMinutes + (stopNext.delayMinutes ?? 0)

        let denominator = departNext - departI
        let fraction: CGFloat
        if denominator <= 0 {
            fraction = 1.0
        } else {
            fraction = min(max(CGFloat(currentMinutes - departI) / CGFloat(denominator), 0.0), 1.0)
        }

        currentSegmentIndex = passedIndex
        trainPosition = (CGFloat(passedIndex) + fraction) / CGFloat(stops.count - 1)
    }

    // MARK: - Helpers prives

    /// Parse un horaire GTFS "HH:MM:SS" en minutes depuis minuit.
    /// Gere les heures > 23 (trains de nuit GTFS) en conservant la valeur brute.
    static func parseGTFSTimeToMinutes(_ timeString: String) -> Int {
        let parts = timeString.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return 0 }
        return parts[0] * 60 + parts[1]
    }

    /// Parse un temps Navitia en minutes depuis minuit.
    /// Accepte :
    ///  - "20260228T121000" (navitia datetime, depuis /departures)
    ///  - "121000"          (navitia-time HHMMSS, depuis /vehicle_journeys)
    ///  - "12:10:00"        (navitia-time HH:MM:SS, variante)
    static func parseNavitiaDatetimeToMinutes(_ datetime: String) -> Int {
        // Cas 1 : datetime complet avec separateur "T" — "20260228T121000"
        if let tRange = datetime.range(of: "T") {
            let timeStr = String(datetime[tRange.upperBound...])
            guard timeStr.count >= 4 else { return 0 }
            let hours = Int(timeStr.prefix(2)) ?? 0
            let mins  = Int(timeStr.dropFirst(2).prefix(2)) ?? 0
            return hours * 60 + mins
        }
        // Cas 2 : format HH:MM:SS avec colons
        if datetime.contains(":") {
            let parts = datetime.split(separator: ":").compactMap { Int($0) }
            guard parts.count >= 2 else { return 0 }
            return parts[0] * 60 + parts[1]
        }
        // Cas 3 : HHMMSS (6 chiffres bruts)
        guard datetime.count >= 4 else { return 0 }
        let hours = Int(datetime.prefix(2)) ?? 0
        let mins  = Int(datetime.dropFirst(2).prefix(2)) ?? 0
        return hours * 60 + mins
    }

    /// Formate des minutes depuis minuit en "HH:MM" pour l'affichage.
    /// Applique un modulo 24 pour les heures GTFS > 23.
    static func formatMinutesToDisplay(_ minutes: Int) -> String {
        let hours = (minutes / 60) % 24
        let mins = minutes % 60
        return String(format: "%02d:%02d", hours, mins)
    }

    /// Heure actuelle en minutes depuis minuit.
    static func currentTimeInMinutes() -> Int {
        let calendar = Calendar.current
        let now = Date()
        let hours = calendar.component(.hour, from: now)
        let minutes = calendar.component(.minute, from: now)
        return hours * 60 + minutes
    }
}
