import SwiftUI

/// Affiche une ligne dans la liste des départs : heure principale, destination, et badge statut temps réel.
/// Le rendu s'adapte selon la disponibilité des informations SIRI (realTimeInfo).
struct DepartureRowView: View {
    let departure: LineDetailViewModel.Departure

    var body: some View {
        HStack(spacing: 12) {
            // MARK: Heure principale
            timeColumn

            // MARK: Destination et informations secondaires
            VStack(alignment: .leading, spacing: 2) {
                Text(departure.headsign)
                    .font(.body)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let mission = departure.missionCode {
                        Text(mission)
                            .font(.caption2)
                            .fontWeight(.semibold)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.secondary.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    if let arrival = departure.arrivalTime {
                        Text("Arrivée : \(arrival)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: departure.missionCode != nil || departure.arrivalTime != nil ? nil : 0)
            }

            Spacer()

            // MARK: Badge statut temps réel
            statusBadge
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(departureAccessibilityLabel)
    }

    private var departureAccessibilityLabel: String {
        var parts: [String] = []
        parts.append("Départ \(departure.displayDepartureTime)")
        parts.append("vers \(departure.headsign)")
        if let mission = departure.missionCode {
            parts.append("mission \(mission)")
        }
        if let rt = departure.realTimeInfo {
            switch rt.status {
            case .cancelled: parts.append("Supprimé")
            case .delayed:
                if let d = rt.delayMinutes { parts.append("Retard de \(d) minutes") }
                else { parts.append("En retard") }
            case .onTime: parts.append("À l'heure")
            case .early: parts.append("En avance")
            case .unknown: break
            }
        } else {
            parts.append("Horaire théorique")
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Colonne heure

    @ViewBuilder
    private var timeColumn: some View {
        if let rt = departure.realTimeInfo {
            switch rt.status {
            case .cancelled:
                // Heure GTFS barrée pour les trains supprimés
                Text(departure.displayDepartureTime)
                    .font(.title3)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .strikethrough(true, color: .secondary)
                    .foregroundStyle(.secondary)
                    .frame(width: 60, alignment: .leading)

            case .delayed where rt.delayMinutes != nil:
                // Heure temps réel en rouge + heure théorique barrée en dessous
                VStack(alignment: .leading, spacing: 1) {
                    Text(rt.displayExpectedTime)
                        .font(.title3)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(.orange)

                    Text(rt.displayAimedTime)
                        .font(.caption2)
                        .monospacedDigit()
                        .strikethrough(true, color: .secondary)
                        .foregroundStyle(.secondary)
                }
                .frame(width: 60, alignment: .leading)

            default:
                // Heure GTFS standard (onTime, early, unknown)
                Text(departure.displayDepartureTime)
                    .font(.title3)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .frame(width: 60, alignment: .leading)
            }
        } else {
            // Pas de données temps réel — heure GTFS théorique
            Text(departure.displayDepartureTime)
                .font(.title3)
                .fontWeight(.semibold)
                .monospacedDigit()
                .frame(width: 60, alignment: .leading)
        }
    }

    // MARK: - Badge statut

    @ViewBuilder
    private var statusBadge: some View {
        if let rt = departure.realTimeInfo {
            switch rt.status {
            case .cancelled:
                StatusBadge(text: "Supprimé", color: .red)

            case .delayed:
                if let delay = rt.delayMinutes {
                    StatusBadge(text: "+\(delay) min", color: .orange)
                } else {
                    StatusBadge(text: "Retard", color: .orange)
                }

            case .onTime:
                StatusBadge(text: "À l'heure", color: .green)

            case .early:
                StatusBadge(text: "En avance", color: .blue)

            case .unknown:
                StatusBadge(text: "–", color: .secondary)
            }
        } else {
            StatusBadge(text: "Théorique", color: .secondary)
        }
    }
}

// MARK: - Badge réutilisable

struct StatusBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2)
            .fontWeight(.semibold)
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(color.opacity(0.15))
            .clipShape(Capsule())
            .accessibilityLabel(text)
    }
}

// MARK: - Preview

#Preview {
    let rtOnTime = LineDetailViewModel.Departure.RealTimeInfo(
        expectedDeparture: Calendar.current.date(bySettingHour: 7, minute: 42, second: 0, of: Date())!,
        aimedDeparture: Calendar.current.date(bySettingHour: 7, minute: 42, second: 0, of: Date())!,
        status: .onTime,
        delayMinutes: nil
    )
    let rtDelayed = LineDetailViewModel.Departure.RealTimeInfo(
        expectedDeparture: Calendar.current.date(bySettingHour: 7, minute: 55, second: 0, of: Date())!,
        aimedDeparture: Calendar.current.date(bySettingHour: 7, minute: 48, second: 0, of: Date())!,
        status: .delayed,
        delayMinutes: 7
    )
    let rtCancelled = LineDetailViewModel.Departure.RealTimeInfo(
        expectedDeparture: Calendar.current.date(bySettingHour: 8, minute: 10, second: 0, of: Date())!,
        aimedDeparture: Calendar.current.date(bySettingHour: 8, minute: 10, second: 0, of: Date())!,
        status: .cancelled,
        delayMinutes: nil
    )

    List {
        // Transilien avec code mission (SOPA)
        DepartureRowView(departure: LineDetailViewModel.Departure(
            id: "trip-0",
            tripId: "trip-0",
            headsign: "Saint-Nom-la-Bretèche Forêt de Marly",
            missionCode: "SOPA",
            departureTime: "21:51:00",
            arrivalTime: nil
        ))
        // RER sans code mission, à l'heure
        DepartureRowView(departure: LineDetailViewModel.Departure(
            id: "trip-1",
            tripId: "trip-1",
            headsign: "Cergy-le-Haut",
            departureTime: "07:42:00",
            arrivalTime: nil,
            realTimeInfo: rtOnTime
        ))
        // En retard + code mission
        DepartureRowView(departure: LineDetailViewModel.Departure(
            id: "trip-2",
            tripId: "trip-2",
            headsign: "Versailles Rive Droite",
            missionCode: "VOLA",
            departureTime: "07:48:00",
            arrivalTime: "08:15:00",
            realTimeInfo: rtDelayed
        ))
        // Supprimé
        DepartureRowView(departure: LineDetailViewModel.Departure(
            id: "trip-3",
            tripId: "trip-3",
            headsign: "Marne-la-Vallée",
            departureTime: "25:10:00",
            arrivalTime: nil,
            realTimeInfo: rtCancelled
        ))
    }
    .listStyle(.plain)
}
