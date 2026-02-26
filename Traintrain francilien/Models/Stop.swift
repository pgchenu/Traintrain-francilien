import Foundation
import SwiftData

@Model
final class Stop {
    var stopId: String
    var name: String
    var latitude: Double
    var longitude: Double
    var platformCode: String?
    var parentStationId: String?

    init(
        stopId: String,
        name: String,
        latitude: Double,
        longitude: Double,
        platformCode: String? = nil,
        parentStationId: String? = nil
    ) {
        self.stopId = stopId
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.platformCode = platformCode
        self.parentStationId = parentStationId
    }
}
