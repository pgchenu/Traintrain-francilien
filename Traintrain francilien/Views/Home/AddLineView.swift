import SwiftUI
import SwiftData

struct AddLineView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var searchText = ""
    @Query(sort: \Line.shortName) private var allLines: [Line]

    var filteredLines: [Line] {
        if searchText.isEmpty {
            return allLines
        }
        let q = searchText.lowercased()
        return allLines.filter {
            $0.name.lowercased().contains(q) || $0.shortName.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if allLines.isEmpty {
                    ContentUnavailableView(
                        "Aucune ligne disponible",
                        systemImage: "tram.fill",
                        description: Text("Les données horaires ne sont pas encore chargées.")
                    )
                } else if filteredLines.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                } else {
                    ForEach(filteredLines) { line in
                        NavigationLink {
                            SelectSegmentView(line: line, onSubscribe: { from, to in
                                subscribe(to: line, from: from, to: to)
                                dismiss()
                            })
                        } label: {
                            LineRowView(line: line)
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Rechercher une ligne...")
            .navigationTitle("Ajouter une ligne")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
            }
        }
    }

    private func subscribe(to line: Line, from: Stop?, to: Stop?) {
        let descriptor = FetchDescriptor<Subscription>()
        let count = (try? modelContext.fetchCount(descriptor)) ?? 0

        let subscription = Subscription(
            id: UUID(),
            lineId: line.id,
            fromStopId: from?.stopId,
            toStopId: to?.stopId,
            fromStopName: from?.name,
            toStopName: to?.name,
            createdAt: Date(),
            displayOrder: count,
            line: line
        )
        modelContext.insert(subscription)
        try? modelContext.save()
    }
}

#Preview {
    AddLineView()
        .modelContainer(for: [Line.self, Stop.self, Subscription.self], inMemory: true)
}
