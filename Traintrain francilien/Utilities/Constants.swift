import Foundation

enum Constants {
    enum API {
        static let primBaseURL = "https://api-iv.iledefrance-mobilites.fr"
        static let refreshInterval: TimeInterval = 60 // secondes
    }

    enum Cache {
        static let gtfsMaxAgeHours: Int = 24
        static let realtimeMaxAgeSeconds: Int = 120
    }

    enum GTFS {
        // Noms des fichiers GTFS embarqués
        static let stopsFile = "stops.txt"
        static let routesFile = "routes.txt"
        static let tripsFile = "trips.txt"
        static let stopTimesFile = "stop_times.txt"
        static let calendarFile = "calendar.txt"

        // URL de téléchargement du feed GTFS IDFM (mis à jour régulièrement par IDFM)
        static let downloadURL = "https://eu.ftp.opendatasoft.com/stif/GTFS/IDFM-gtfs.zip"
    }
}
