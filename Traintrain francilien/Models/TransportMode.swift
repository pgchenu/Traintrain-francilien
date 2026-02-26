import Foundation

enum TransportMode: String, Codable {
    case train = "train"
    case rer = "rer"
    case metro = "metro"
    case bus = "bus"
    case tram = "tram"
    case transilien = "transilien"
    case other = "other"
}
