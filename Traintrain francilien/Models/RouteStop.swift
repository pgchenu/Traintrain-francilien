import Foundation
import SwiftData

/// Relation directe route → station parente, extraite de stop_times.txt lors du parsing GTFS.
/// Stocke ~73 000 paires uniques (vs 10 M lignes de stop_times) pour permettre de filtrer
/// les arrêts par ligne dans le StopPickerView, sans charger les horaires complets.
@Model
final class RouteStop {
    var routeId: String
    var stopId: String  // ID de la station parente (parentStationId résolu, ou stopId si standalone)

    init(routeId: String, stopId: String) {
        self.routeId = routeId
        self.stopId = stopId
    }
}
