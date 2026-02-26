import Foundation
import SwiftData

@Model
final class Line {
    var id: String
    var name: String
    var shortName: String
    var colorHex: String
    var textColorHex: String
    var mode: TransportMode
    var operatorName: String
    @Relationship(deleteRule: .cascade) var subscriptions: [Subscription] = []

    init(
        id: String,
        name: String,
        shortName: String,
        colorHex: String,
        textColorHex: String,
        mode: TransportMode,
        operatorName: String
    ) {
        self.id = id
        self.name = name
        self.shortName = shortName
        self.colorHex = colorHex
        self.textColorHex = textColorHex
        self.mode = mode
        self.operatorName = operatorName
    }
}
