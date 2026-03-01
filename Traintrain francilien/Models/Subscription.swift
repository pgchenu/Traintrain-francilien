import Foundation
import SwiftData

@Model
final class Subscription {
    var id: UUID
    var lineId: String
    var fromStopId: String?
    var toStopId: String?
    var fromStopName: String?
    var toStopName: String?
    var preferredRouteId: String?   // route_id Navitia du sens souhaité
    var createdAt: Date
    var displayOrder: Int
    @Relationship var line: Line?

    init(
        id: UUID = UUID(),
        lineId: String,
        fromStopId: String? = nil,
        toStopId: String? = nil,
        fromStopName: String? = nil,
        toStopName: String? = nil,
        preferredRouteId: String? = nil,
        createdAt: Date = Date(),
        displayOrder: Int = 0,
        line: Line? = nil
    ) {
        self.id = id
        self.lineId = lineId
        self.fromStopId = fromStopId
        self.toStopId = toStopId
        self.fromStopName = fromStopName
        self.toStopName = toStopName
        self.preferredRouteId = preferredRouteId
        self.createdAt = createdAt
        self.displayOrder = displayOrder
        self.line = line
    }
}
