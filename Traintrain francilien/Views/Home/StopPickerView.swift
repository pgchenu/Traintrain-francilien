import SwiftUI
import SwiftData

struct StopPickerView: View {
    let line: Line
    @Binding var selectedStop: Stop?
    let title: String

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    /// Paires (routeId, stationId) pour la ligne sélectionnée — ~30–50 entrées.
    @Query private var routeStops: [RouteStop]

    /// Stations parentes uniquement (pas de doublons de quais).
    @Query(
        filter: #Predicate<Stop> { $0.parentStationId == nil },
        sort: \Stop.name
    ) private var parentStations: [Stop]

    init(line: Line, selectedStop: Binding<Stop?>, title: String) {
        self.line = line
        self._selectedStop = selectedStop
        self.title = title
        let routeId = line.id
        self._routeStops = Query(filter: #Predicate<RouteStop> { $0.routeId == routeId })
    }

    private var lineStationIds: Set<String> {
        Set(routeStops.map { $0.stopId })
    }

    var filteredStops: [Stop] {
        let ids = lineStationIds
        if searchText.isEmpty {
            return parentStations.filter { ids.contains($0.stopId) }
        }
        let q = searchText.lowercased()
        return parentStations.filter {
            ids.contains($0.stopId) && $0.name.lowercased().contains(q)
        }
    }

    var body: some View {
        List {
            if filteredStops.isEmpty {
                if searchText.isEmpty {
                    ContentUnavailableView(
                        "Aucun arrêt disponible",
                        systemImage: "tram.fill",
                        description: Text("Les données de la ligne \(line.shortName) ne sont pas encore chargées.")
                    )
                } else {
                    ContentUnavailableView.search(text: searchText)
                }
            } else {
                ForEach(filteredStops, id: \.stopId) { stop in
                    Button {
                        selectedStop = stop
                        dismiss()
                    } label: {
                        HStack {
                            Text(stop.name)
                                .foregroundStyle(.primary)
                            Spacer()
                            if selectedStop?.stopId == stop.stopId {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                    .accessibilityLabel(stop.name)
                    .accessibilityAddTraits(selectedStop?.stopId == stop.stopId ? .isSelected : [])
                    .accessibilityHint("Sélectionner cette gare")
                }
            }
        }
        .searchable(text: $searchText, prompt: "Rechercher une gare…")
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    let line = Line(
        id: "1",
        name: "Métro Ligne 1",
        shortName: "1",
        colorHex: "#FFCC00",
        textColorHex: "#000000",
        mode: .metro,
        operatorName: "RATP"
    )
    return StopPickerView(line: line, selectedStop: .constant(nil), title: "Gare de départ")
        .modelContainer(for: [Line.self, Stop.self], inMemory: true)
}
