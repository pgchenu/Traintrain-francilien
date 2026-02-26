import Foundation
import SwiftData

@Model
final class Route {
    var routeId: String
    var shortName: String
    var longName: String
    var routeType: Int
    var colorHex: String
    var textColorHex: String
    var agencyId: String

    init(
        routeId: String,
        shortName: String,
        longName: String,
        routeType: Int,
        colorHex: String,
        textColorHex: String,
        agencyId: String
    ) {
        self.routeId = routeId
        self.shortName = shortName
        self.longName = longName
        self.routeType = routeType
        self.colorHex = colorHex
        self.textColorHex = textColorHex
        self.agencyId = agencyId
    }
}
