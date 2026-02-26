import SwiftUI

/// Affiche une ligne dans la liste des départs : heure, destination, et statut temps réel.
/// Le statut "À l'heure" est un placeholder — il sera remplacé par les données SIRI Lite en Phase 2.
struct DepartureRowView: View {
    let departure: LineDetailViewModel.Departure

    var body: some View {
        HStack(spacing: 12) {
            // Heure de départ formatée (HH:MM, avec modulo 24 pour les trains de nuit GTFS)
            Text(departure.displayDepartureTime)
                .font(.title3)
                .fontWeight(.semibold)
                .monospacedDigit()
                .frame(width: 60, alignment: .leading)

            // Destination et heure d'arrivée optionnelle (segment gare-à-gare)
            VStack(alignment: .leading, spacing: 2) {
                Text(departure.headsign)
                    .font(.body)
                    .lineLimit(1)

                if let arrival = departure.arrivalTime {
                    Text("Arrivée : \(arrival)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            // Placeholder statut temps réel — sera enrichi en Phase 2 via SIRI Lite
            Text("À l'heure")
                .font(.caption)
                .foregroundStyle(.green)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Preview

#Preview {
    List {
        DepartureRowView(departure: LineDetailViewModel.Departure(
            id: "trip-1",
            tripId: "trip-1",
            headsign: "Cergy-le-Haut",
            departureTime: "07:42:00",
            arrivalTime: nil
        ))
        DepartureRowView(departure: LineDetailViewModel.Departure(
            id: "trip-2",
            tripId: "trip-2",
            headsign: "Boissy-Saint-Léger",
            departureTime: "07:48:00",
            arrivalTime: "08:15:00"
        ))
        // Train de nuit : heure GTFS > 24h
        DepartureRowView(departure: LineDetailViewModel.Departure(
            id: "trip-3",
            tripId: "trip-3",
            headsign: "Marne-la-Vallée",
            departureTime: "25:10:00",
            arrivalTime: nil
        ))
    }
    .listStyle(.plain)
}
