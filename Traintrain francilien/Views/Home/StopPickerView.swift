import SwiftUI
import SwiftData

struct StopPickerView: View {
    let line: Line
    @Binding var selectedStop: Stop?
    let title: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var searchText = ""
    @Query(sort: \Stop.name) private var allStops: [Stop]

    var filteredStops: [Stop] {
        if searchText.isEmpty {
            return Array(allStops.prefix(100))
        }
        let q = searchText.lowercased()
        return allStops.filter { $0.name.lowercased().contains(q) }
    }

    var body: some View {
        List(filteredStops, id: \.stopId) { stop in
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
        }
        .searchable(text: $searchText, prompt: "Rechercher une gare...")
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
