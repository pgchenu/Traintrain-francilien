import Foundation

enum TransportMode: String, Codable {
    case train = "train"
    case rer = "rer"
    case metro = "metro"
    case bus = "bus"
    case tram = "tram"
    case transilien = "transilien"
    case other = "other"

    var displayName: String {
        switch self {
        case .metro:               return "Métro"
        case .rer:                 return "RER"
        case .transilien, .train:  return "Transilien"
        case .tram:                return "Tramway"
        case .bus:                 return "Bus"
        case .other:               return "Autre"
        }
    }

    var sortOrder: Int {
        switch self {
        case .rer:                 return 0
        case .metro:               return 1
        case .transilien, .train:  return 2
        case .tram:                return 3
        case .bus:                 return 4
        case .other:               return 5
        }
    }

    var systemImage: String {
        switch self {
        case .metro:      return "tram.fill"
        case .rer:        return "train.side.front.car"
        case .transilien: return "train.side.front.car"
        case .tram:       return "tram"
        case .bus:        return "bus.fill"
        case .train:      return "train.side.front.car"
        case .other:      return "questionmark.circle"
        }
    }
}
