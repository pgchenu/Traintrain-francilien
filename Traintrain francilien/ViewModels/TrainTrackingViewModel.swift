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

    private var timer: Timer? = nil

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

        do {
            let targetTripId = tripId
            let descriptor = FetchDescriptor<StopTime>(
                predicate: #Predicate { $0.tripId == targetTripId },
                sortBy: [SortDescriptor(\.stopSequence, order: .forward)]
            )
            let stopTimes = try modelContext.fetch(descriptor)

            guard !stopTimes.isEmpty else {
                errorMessage = "Aucun arret trouve pour ce train."
                isLoading = false
                return
            }

            var trainStops: [TrainStop] = []

            for st in stopTimes {
                let stopName = try fetchStopName(stopId: st.stopId, modelContext: modelContext)
                let arrivalMinutes = Self.parseGTFSTimeToMinutes(st.arrivalTime)
                let departureMinutes = Self.parseGTFSTimeToMinutes(st.departureTime)

                var stop = TrainStop(
                    id: st.stopId,
                    stopId: st.stopId,
                    name: stopName,
                    sequence: st.stopSequence,
                    theoreticalArrival: Self.formatMinutesToDisplay(arrivalMinutes),
                    theoreticalDeparture: Self.formatMinutesToDisplay(departureMinutes),
                    theoreticalDepartureMinutes: departureMinutes,
                    delayMinutes: initialRealTimeInfo?.delayMinutes,
                    status: initialRealTimeInfo?.status
                )

                // Si pas d'info temps reel, marquer comme "unknown"
                if initialRealTimeInfo == nil {
                    stop.status = nil
                    stop.delayMinutes = nil
                }

                trainStops.append(stop)
            }

            stops = trainStops
            computePosition()
        } catch {
            errorMessage = "Erreur de chargement : \(error.localizedDescription)"
        }

        isLoading = false
    }

    // MARK: - Tracking

    func startTracking() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.computePosition()
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    func stopTracking() {
        timer?.invalidate()
        timer = nil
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

    private func fetchStopName(stopId: String, modelContext: ModelContext) throws -> String {
        let descriptor = FetchDescriptor<Stop>(
            predicate: #Predicate { $0.stopId == stopId }
        )
        let results = try modelContext.fetch(descriptor)
        return results.first?.name ?? stopId
    }

    /// Parse un horaire GTFS "HH:MM:SS" en minutes depuis minuit.
    /// Gere les heures > 23 (trains de nuit GTFS) en conservant la valeur brute.
    static func parseGTFSTimeToMinutes(_ timeString: String) -> Int {
        let parts = timeString.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return 0 }
        return parts[0] * 60 + parts[1]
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
