import Foundation
import SwiftData

@Model
final class Trip {
    var tripId: String
    var routeId: String
    var serviceId: String
    var headsign: String
    var directionId: Int
    var shapeId: String?

    init(
        tripId: String,
        routeId: String,
        serviceId: String,
        headsign: String,
        directionId: Int,
        shapeId: String? = nil
    ) {
        self.tripId = tripId
        self.routeId = routeId
        self.serviceId = serviceId
        self.headsign = headsign
        self.directionId = directionId
        self.shapeId = shapeId
    }
}
