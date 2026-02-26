import Foundation
import SwiftData

@Model
final class StopTime {
    var tripId: String
    var arrivalTime: String
    var departureTime: String
    var stopId: String
    var stopSequence: Int
    var pickupType: Int
    var dropOffType: Int

    init(
        tripId: String,
        arrivalTime: String,
        departureTime: String,
        stopId: String,
        stopSequence: Int,
        pickupType: Int = 0,
        dropOffType: Int = 0
    ) {
        self.tripId = tripId
        self.arrivalTime = arrivalTime
        self.departureTime = departureTime
        self.stopId = stopId
        self.stopSequence = stopSequence
        self.pickupType = pickupType
        self.dropOffType = dropOffType
    }
}
